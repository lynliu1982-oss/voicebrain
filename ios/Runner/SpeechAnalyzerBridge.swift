// 苹果原生 SpeechAnalyzer —— 录音与转写同步进行。
//
// 为什么单独写这个文件：
//   Flutter 生态里没有任何插件提供 SpeechAnalyzer（iOS 26 才有的新框架），
//   只有 SFSpeechRecognizer 的老封装。所以这里直接用 Swift 调系统框架，
//   通过 MethodChannel 跟 Dart 通信。
//
// 和旧方案（SFSpeechRecognizer / whisper）的本质区别：
//   - 旧：录完一段音频文件 → 再整段识别。（长录音必须切片拼接，漏字）
//   - 新：Set<AnalyzerInput> 流式喂音频 → 边录边出字。（不分段，理论上不漏）
//
// 音频来源：
//   用 AVCaptureSession + AVCaptureAudioDataOutput 拿到原始 PCM，
//   一路写文件（保证录音还能存下来），一路交给 SpeechAnalyzer。
//   不用 AVAudioEngine，是因为它和 Flutter 的 record 插件共用麦克风会冲突。

import AVFoundation
import Flutter
import Foundation
import Speech

@available(iOS 26.0, *)
final class SpeechAnalyzerBridge: NSObject {
  static let shared = SpeechAnalyzerBridge()

  private let channelName = "voicebrain/speech_analyzer"

  // 音频采集
  private var captureSession: AVCaptureSession?
  private var audioOutput: AVCaptureAudioDataOutput?
  private let captureQueue = DispatchQueue(label: "voicebrain.capture")

  // 音频写入（m4a）
  // 用 AVAssetWriter 而不是 AVAudioFile：后者往 m4a 里写 AAC 会报 !dat（格式不支持）
  private var assetWriter: AVAssetWriter?
  private var writerInput: AVAssetWriterInput?
  private var finishedAudio = false
  private var audioFileURL: URL?
  /// 【延迟测量】录音开始时刻 + 已打印到第几秒，用来算送帧是否落后于现实时间
  private var startedAt: CFTimeInterval = 0
  private var lastLatBucket = -1
  /// 写文件是否已经报过错。损坏一次就不再重试，避免同一错误刷屏
  private var audioWriteFailed = false
  private let writeQueue = DispatchQueue(label: "voicebrain.write")

  // 转写
  private var analyzer: SpeechAnalyzer?
  private var transcriber: SpeechTranscriber?
  private var analyzerFormat: AVAudioFormat?
  private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
  private var resultsTask: Task<Void, Never>?
  private var converter: AVAudioConverter?

  // 语言资源（离线识别包）准备状态（Dart 侧读这个）
  /// 宿主页面：把进度推给 Dart 的独立事件通道
  private let assetEvents = SpeechAssetStreamHandler()
  /// 正在进行的安装任务。重复调用复用同一个任务，绝不重复下载
  private var assetTask: Task<Void, Error>?
  /// 进度轮询定时器（Foundation Progress 只有拉取式，没有回调）
  private var assetProgressTimer: Timer?

  // 实时文本（Dart 侧读这个）
  private var volatileText = ""
  private var finalizedText = ""
  private var eventSink: FlutterEventSink?

  // 状态
  private var running = false
  private var pendingStopResult: FlutterResult?
  private var analyzerLocale = ""

  // 转录链路计数（只读诊断，用来定位第一个失败点）
  private var feedFrameCount = 0
  private var feedYieldCount = 0
  private var convertFailCount = 0
  private var asrResultCount = 0
  private var pushTextCount = 0
  /// 已经送进识别器的音频累计秒数（用每块样本数换算），用来判断"音频到底进去多少"
  private var fedSeconds: Double = 0
  /// 上一次打印 T4 的时间桶（每 5 秒一条），避免刷屏
  private var lastFeedLogBucket = -1
  /// 每 5 秒打一条"识别器收到多少、有没有吐字"心跳
  private var heartbeatTask: Task<Void, Never>?

  /// 【诊断·只读】每次申请语言资源前后的预留快照，只追加不参与逻辑
  private var localeAuditLog: [String] = []

  /// 【诊断·只读】资源生命周期时间线的每一帧
  private var reservationFrames: [String] = []

  /// 【诊断·只读】上一帧的语言集合，用来算"新增/消失"
  private var lastFrameIds: Set<String> = []

  // ──────────────────── 预留生命周期记账（A 方案） ────────────────────
  //
  // 为什么需要：AssetInventory 给每个 App 的预留名额有上限（maximumReservedLocales），
  // 官方文档写明「申请资源时由框架自动预留」，且「不再需要时必须调用
  // release(reservedLocale:) 归还」。本工程以前只申请、从不归还，
  // 录够次数就把名额占满，此后每次识别都会报 Too many allocated locales。
  //
  // 记账三件套：
  //   localeInUse       当前有几个活跃任务在用这个 locale（> 0 绝不释放）
  //   reservationLedger 本功能确认由自己产生的预留（持久化，跨启动可用）
  //   protectedLocales  明确保留、不参与清理的 locale（当前为空）

  /// 正在使用某个 locale 的活跃任务数。复数任务共用同一语言时靠它避免误放。
  private var localeInUse: [String: Int] = [:]

  /// 【A 方案】资源生命周期日志（只记录，不参与任何判断）
  private var resLog: [String] = []

  private let ledgerKey = "va.speech.reservedLedger"
  private let ledgerClaimedKey = "va.speech.ledgerClaimed"
  private let resLogKey = "va.speech.reservationLog"

  /// 明确受保护、不参与清理的 locale。目前为空；
  /// 将来若有别的模块共用同一套语言资源，只把它的 locale 加进来即可。
  private let protectedLocales: Set<String> = []

  /// 归一化 locale 标识，用于比较（大小写、连字符与下划线都不敏感）。
  private func cid(_ identifier: String) -> String {
    identifier.replacingOccurrences(of: "-", with: "_").lowercased()
  }

  /// 两个标识是否指同一个语言资源。
  /// 标识符不完全相等时退一步比较「语言 / 脚本 / 地区」三段。
  private func sameLocale(_ a: String, _ b: String) -> Bool {
    if cid(a) == cid(b) { return true }
    let la = Locale(identifier: a)
    let lb = Locale(identifier: b)
    guard let ga = la.language.languageCode?.identifier.lowercased(),
          ga == lb.language.languageCode?.identifier.lowercased()
    else { return false }
    let sa = la.language.script?.identifier
    let sb = lb.language.script?.identifier
    if sa != nil, sb != nil, sa != sb { return false }
    return la.region?.identifier.uppercased() == lb.region?.identifier.uppercased()
  }

  private func loadLedger() -> Set<String> {
    Set(UserDefaults.standard.stringArray(forKey: ledgerKey) ?? [])
  }

  private func saveLedger(_ values: Set<String>) {
    UserDefaults.standard.set(Array(values).sorted(), forKey: ledgerKey)
  }

  private func ledgerAdd(_ key: String) {
    var values = loadLedger()
    guard !values.contains(key) else { return }
    values.insert(key)
    saveLedger(values)
  }

  private func ledgerRemove(_ key: String) {
    var values = loadLedger()
    guard values.contains(key) else { return }
    values.remove(key)
    saveLedger(values)
  }

  /// 写一条资源日志：内存 + UserDefaults（跨重启可查）+ 系统日志（Console 可见）。
  private func rlog(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    let line = "[\(stamp)] \(message)"
    NSLog("[SpeechRes] %@", line)
    resLog.append(line)
    if resLog.count > 300 { resLog.removeFirst(resLog.count - 300) }

    var persisted = UserDefaults.standard.stringArray(forKey: resLogKey) ?? []
    persisted.append(line)
    if persisted.count > 300 { persisted.removeFirst(persisted.count - 300) }
    UserDefaults.standard.set(persisted, forKey: resLogKey)
  }

  /// 取回资源日志（优先用本次进程内的，没有则读持久化）。
  private func allResLog() -> [String] {
    if !resLog.isEmpty { return resLog }
    return UserDefaults.standard.stringArray(forKey: resLogKey) ?? []
  }

  private func idsOf(_ locales: [Locale]) -> String {
    locales.isEmpty ? "空" : locales.map { $0.identifier }.joined(separator: ",")
  }

  /// 在当前预留列表里找出这个 key 对应的 Locale 对象。
  private func reservedObject(for key: String) async -> Locale? {
    let reserved = await AssetInventory.reservedLocales
    return reserved.first { sameLocale(key, $0.identifier) }
  }

  /// 申请成功后登记：这个 locale 现在被本功能占用，并写进待释放清单。
  private func noteReserved(_ localeId: String) {
    guard !localeId.isEmpty else { return }
    let key = cid(localeId)
    localeInUse[key, default: 0] += 1
    ledgerAdd(key)
    rlog("登记预留 \(key)：在用任务=\(localeInUse[key] ?? 0)，待释放清单 \(loadLedger().count) 项")
  }

  /// 归还一个任务对某个 locale 的占用。
  ///
  /// 只有「最后一个使用者」才会真的调用 AssetInventory.release()，
  /// 避免同一语言被两个任务共用时，一个结束就把另一个还在用的资源放掉。
  /// 返回是否真的向系统发起了 release 并成功。
  @discardableResult
  private func releaseReservation(_ localeId: String, reason: String) async -> Bool {
    guard !localeId.isEmpty else {
      rlog("\(reason)：没有记录在案的 locale，跳过释放")
      return false
    }

    let key = cid(localeId)
    let inUse = localeInUse[key] ?? 0

    if inUse > 1 {
      localeInUse[key] = inUse - 1
      rlog("\(reason)：\(key) 仍被 \(inUse - 1) 个任务使用，本次不释放")
      return false
    }

    // 本功能从未登记过这个 locale（说明不是我们占的），一律不动
    guard inUse > 0 || loadLedger().contains(key) else {
      rlog("\(reason)：\(key) 不在本功能占用记录里，跳过释放（避免误放别人的资源）")
      return false
    }

    localeInUse.removeValue(forKey: key)

    guard let target = await reservedObject(for: key) else {
      ledgerRemove(key)
      rlog("\(reason)：\(key) 已不在预留列表里，无需释放")
      return false
    }

    let ok = await AssetInventory.release(reservedLocale: target)
    if ok {
      ledgerRemove(key)
      rlog("\(reason)：已释放 \(target.identifier) ✅")
    } else {
      // 失败时留在待释放清单里，下次清理会重试
      ledgerAdd(key)
      rlog("\(reason)：释放 \(target.identifier) 失败 ❌（release 返回 false），已留在待释放清单")
    }
    return ok
  }

  /// 清理「本功能产生的历史残留」。
  ///
  /// 释放条件必须同时满足：
  ///   1. 不是本次要用的（keeping）
  ///   2. 没有任务在用（localeInUse == 0）
  ///   3. 不在保护清单里
  ///   4. 能证明由本功能产生（在待释放清单里）
  ///
  /// 关于「证明」：老版本没有记账，那批预留无法逐条溯源。本工程能触发预留的
  /// 入口只有 prepareAnalyzer 里的 assetInstallationRequest 一处（reserve() 从未被调用），
  /// 所以老版本遗留的预留只能由本功能产生 —— 首次运行时一次性认领，并把这条依据写进日志。
  private func reconcileHistoricalReservations(reason: String, keeping: Set<String>) async {
    let reserved = await AssetInventory.reservedLocales
    let maxReserved = await AssetInventory.maximumReservedLocales
    rlog("\(reason)：清理前 已预留 \(reserved.count)/\(maxReserved)，列表=\(idsOf(reserved))")

    var ledger = loadLedger()

    if !UserDefaults.standard.bool(forKey: ledgerClaimedKey) {
      let claimed = reserved.filter { !keeping.contains(cid($0.identifier)) }
      if !claimed.isEmpty {
        for loc in claimed { ledger.insert(cid(loc.identifier)) }
        rlog("首次认领 \(claimed.count) 项历史预留：\(idsOf(claimed))"
             + "（依据：本工程唯一预留入口是 assetInstallationRequest，reserve() 从未被调用）")
      }
      UserDefaults.standard.set(true, forKey: ledgerClaimedKey)
      saveLedger(ledger)
    }

    var released = 0
    for loc in reserved {
      let key = cid(loc.identifier)
      if keeping.contains(key) { continue }
      if (localeInUse[key] ?? 0) > 0 {
        rlog("保留 \(loc.identifier)：仍有任务在用")
        continue
      }
      if protectedLocales.contains(key) {
        rlog("保留 \(loc.identifier)：在保护清单里")
        continue
      }
      guard ledger.contains(key) else {
        rlog("保留 \(loc.identifier)：无证据表明由本功能产生，不动")
        continue
      }

      let ok = await AssetInventory.release(reservedLocale: loc)
      if ok {
        ledger.remove(key)
        released += 1
        rlog("清理 \(loc.identifier)：释放成功 ✅")
      } else {
        rlog("清理 \(loc.identifier)：释放失败 ❌（release 返回 false），留待下次重试")
      }
    }
    saveLedger(ledger)

    let after = await AssetInventory.reservedLocales
    rlog("\(reason)：清理后 已预留 \(after.count)/\(maxReserved)，本次释放 \(released) 项，列表=\(idsOf(after))")
  }

  /// 【诊断·只读】记录一帧当前的预留语言状态。
  ///
  /// 严格只读：只调用 reservedLocales / maximumReservedLocales 查询，
  /// 不调用 reserve()、不调用 release()、不下载、不安装。
  private func recordReservationFrame(stage: String, localeId: String) async {
    let reserved = await AssetInventory.reservedLocales
    let maxReserved = await AssetInventory.maximumReservedLocales
    let ids = reserved.map { $0.identifier }
    let nowSet = Set(ids)

    let added = nowSet.subtracting(lastFrameIds).sorted()
    let removed = lastFrameIds.subtracting(nowSet).sorted()
    lastFrameIds = nowSet

    let stamp = ISO8601DateFormatter().string(from: Date())
    var line = "[\(stamp)] \(stage)"
    if !localeId.isEmpty { line += " 本次语言=\(localeId)" }
    line += "  上限=\(maxReserved)  当前预留=\(ids.count)"
    line += "  列表=\(ids.isEmpty ? "空" : ids.joined(separator: ","))"
    if !added.isEmpty { line += "  ➕新增=\(added.joined(separator: ","))" }
    if !removed.isEmpty { line += "  ➖消失=\(removed.joined(separator: ","))" }

    reservationFrames.append(line)
    if reservationFrames.count > 40 {
      reservationFrames.removeFirst(reservationFrames.count - 40)
    }
  }

  /// 【诊断·只读】取回完整生命周期时间线
  func reservationTimeline() -> [String] { reservationFrames }

  /// 【诊断·只读】清空时间线，便于做新一轮实验
  func clearReservationTimeline() {
    reservationFrames.removeAll()
    lastFrameIds.removeAll()
    localeAuditLog.removeAll()
  }


  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "bridge_gone", message: "bridge released", details: nil))
        return
      }
      self.handle(call, result: result)
    }

    let events = FlutterEventChannel(
      name: "\(channelName)/text",
      binaryMessenger: messenger
    )
    events.setStreamHandler(self)

    // 语言资源准备进度（checking / downloading / ready / failed + 0~1 的进度）
    let assetChannel = FlutterEventChannel(
      name: "\(channelName)/assets",
      binaryMessenger: messenger
    )
    assetChannel.setStreamHandler(assetEvents)
  }

  // ─────────────────────────── 方法分发 ───────────────────────────

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "isSupported":
      // 能走到这里说明 @available 判断已通过
      result(true)

    case "locales":
      Task { @MainActor in
        let tags = await SpeechTranscriber.supportedLocales.map { $0.identifier }
        result(tags)
      }

    case "localeDebug":
      // 【诊断专用·只读】把 iOS 原生侧看到的所有语言信息原样吐给 Dart。
      // 不改任何行为，只为了让"系统到底报了什么"第一次被真实记录下来。
      let current = Locale.current

      // 每一项同时给出原始 tag 和解析后的三段（语言/文字/地区），
      // 方便确认系统到底带不带脚本代码（Hans / Hant）。
      var preferred: [String] = []
      for tag in Locale.preferredLanguages {
        let parsed = Locale(identifier: tag)
        let lang = parsed.language.languageCode?.identifier ?? "?"
        let script = parsed.language.script?.identifier ?? "-"
        let region = parsed.region?.identifier ?? "-"
        preferred.append("\(tag)   [lang=\(lang) script=\(script) region=\(region)]")
      }

      let currentLang = current.language.languageCode?.identifier ?? "?"
      let currentScript = current.language.script?.identifier ?? "-"
      let currentRegion = current.region?.identifier ?? "-"

      Task { @MainActor in
        // supportedLocales 是异步属性，必须 await
        let supported = await SpeechTranscriber.supportedLocales
        // 与系统语言同语种的苹果支持项，带三段，供判断简繁
        let sameLang: [String] = supported
          .filter { $0.language.languageCode?.identifier == currentLang }
          .map { loc in
            let sc = loc.language.script?.identifier ?? "-"
            let rg = loc.region?.identifier ?? "-"
            return "\(loc.identifier)   [script=\(sc) region=\(rg)]"
          }
        result([
          "current": current.identifier,
          "currentParts": "lang=\(currentLang) script=\(currentScript) region=\(currentRegion)",
          "preferred": preferred,
          "supportedCount": "\(supported.count)",
          "sameLangCandidates": sameLang,
        ])
      }

    case "reservedLocales":
      // 【诊断专用·只读】查询苹果当前"已预留"的语言名额。
      //
      // 严格只读：不调用 reserve()、不调用 release()、
      // 不触发 assetInstallationRequest、不下载/安装任何资源、
      // 不触碰录音流程的任何状态。
      //
      // 注意区分两个概念（不要混为一谈）：
      //   - 已预留(reserved)：占掉配额的语言名额，即 reservedLocales
      //   - 已安装(installed)：语言包是否已下载到本机
      // 这里只查前者，后者不在本次调查范围内。
      Task { @MainActor in
        let now = ISO8601DateFormatter().string(from: Date())
        let maxReserved = await AssetInventory.maximumReservedLocales
        let reserved = await AssetInventory.reservedLocales

        // 逐条给出原始标识符 + 三段拆解，便于人工核对
        let detail: [String] = reserved.map { loc in
          let lang = loc.language.languageCode?.identifier ?? "?"
          let script = loc.language.script?.identifier ?? "-"
          let region = loc.region?.identifier ?? "-"
          return "\(loc.identifier)   [lang=\(lang) script=\(script) region=\(region)]"
        }

        result([
          "queriedAt": now,
          "maxReserved": "\(maxReserved)",
          "reservedCount": "\(reserved.count)",
          "reservedIds": reserved.map { $0.identifier },
          "reservedDetail": detail,
          // 剩余可申请名额（用真实上限算，不假定 5）
          "remaining": "\(maxReserved - reserved.count)",
        ])
      }

    case "releaseNow":
      // 页面退出 / Dart 侧 dispose：先保证还在跑的会话停下来，
      // 再归还它占用的预留。否则退出时资源会一直挂着，逐个累积到名额上限。
      let wasRunning = running
      running = false
      captureQueue.async { [weak self] in
        self?.captureSession?.stopRunning()
      }
      inputContinuation?.finish()
      inputContinuation = nil
      resultsTask?.cancel()
      resultsTask = nil
      let exitingLocale = analyzerLocale
      analyzerLocale = ""
      cleanUp()
      Task {
        await releaseReservation(
          exitingLocale,
          reason: wasRunning ? "页面退出（会话仍在运行）" : "页面退出"
        )
        result(nil)
      }

    case "reservationState":
      // 【A 方案·只读】当前预留 / 占用 / 待释放清单，界面和测试用来核对状态。
      Task { @MainActor in
        let reserved = await AssetInventory.reservedLocales
        let maxReserved = await AssetInventory.maximumReservedLocales
        result([
          "queriedAt": ISO8601DateFormatter().string(from: Date()),
          "maxReserved": "\(maxReserved)",
          "reservedCount": "\(reserved.count)",
          "reservedIds": reserved.map { $0.identifier },
          "inUse": localeInUse.map { "\($0.key)=\($0.value)" }.sorted(),
          "ledger": Array(loadLedger()).sorted(),
        ])
      }

    case "reservationLog":
      // 【A 方案·只读】资源生命周期日志（跨重启保留）
      result(allResLog())

    case "reservationTimeline":
      // 【诊断专用·只读】取回资源生命周期时间线
      result(reservationTimeline())

    case "clearReservationTimeline":
      // 【诊断专用】清空时间线，便于做新一轮实验。不碰预留本身。
      clearReservationTimeline()
      result(nil)

    case "localeAuditLog":
      // 【诊断专用·只读】取回每次申请的预留快照记录
      result(localeAuditLog)

    case "assetStatus":
      // 【只读】这个语言包到底装了没有。不下载、不安装、不预留。
      let localeId = (args["locale"] as? String) ?? ""
      Task { @MainActor in
        let installed = await SpeechTranscriber.installedLocales
        let ok = installed.contains { self.sameLocale($0.identifier, localeId) }
        result([
          "locale": localeId,
          "installed": ok,
          "installedIds": installed.map { $0.identifier },
        ])
      }

    case "prepareAssets":
      // 装了就直接返回 ready（绝不重复下载）；没装才发起苹果规定的安装流程，
      // 进度经 voicebrain/speech_analyzer/assets 通道推给 Dart。
      let localeId = (args["locale"] as? String) ?? ""
      ensureAssetsReady(localeId: localeId, result: result)

    case "requestPermission":
      requestSpeechPermission { granted in result(granted) }

    case "start":
      guard let path = args["path"] as? String,
            let localeId = args["locale"] as? String
      else {
        result(FlutterError(code: "bad_args", message: "缺少 path / locale", details: nil))
        return
      }
      start(path: path, localeId: localeId, append: (args["append"] as? Bool) ?? false, result: result)

    case "stop":
      stop(result: result)

    case "pause":
      pause()
      result(nil)

    case "cancel":
      cancel()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // ─────────────────────────── 权限 ───────────────────────────

  private func requestSpeechPermission(_ done: @escaping (Bool) -> Void) {
    SFSpeechRecognizer.requestAuthorization { status in
      done(status == .authorized)
    }
  }

  // ─────────────────────────── 开始 ───────────────────────────

  private func start(
    path: String,
    localeId: String,
    append: Bool,
    result: @escaping FlutterResult
  ) {
    guard !running else {
      result(FlutterError(code: "already_running", message: "已经在录了", details: nil))
      return
    }

    let url = URL(fileURLWithPath: path)
    if append {
      // 暂停后继续：同一个文件、同一个写入器接着写，绝不删除已录部分
      rlog("[T4] 继续录音：沿用已在写的文件，已写入 \(writtenFrames) 帧")
    } else {
      // 新录音：清掉 Dart 普通录音刚在这个路径上留下的半截 m4a，让写入器从零开始
      try? FileManager.default.removeItem(at: url)
      assetWriter?.cancelWriting()
      assetWriter = nil
      writerInput = nil
      writtenFrames = 0
    }
    audioWriteFailed = false
    finishedAudio = false
    feedFrameCount = 0
    feedYieldCount = 0
    convertFailCount = 0
    asrResultCount = 0
    pushTextCount = 0
    fedSeconds = 0
    lastFeedLogBucket = -1
    audioFileURL = url
    startedAt = CACurrentMediaTime()
    lastLatBucket = -1
    analyzerLocale = localeId
    volatileText = ""
    if !append { finalizedText = "" }
    running = true

    Task {
      do {
        try await prepareAnalyzer(localeId: localeId)
        try await startCapture(writingTo: url)
        result(nil)
      } catch {
        running = false
        cleanUp()
        // 【A 方案】初始化失败也必须归还：可能是申请成功后 format/start 才失败的。
        let failedLocale = analyzerLocale
        analyzerLocale = ""
        await releaseReservation(failedLocale, reason: "初始化失败")
        result(
          FlutterError(
            code: "start_failed",
            message: error.localizedDescription,
            details: "\(error)"
          )
        )
      }
    }
  }

  /// 建识别器、装语言资源、开结果监听。
  private func prepareAnalyzer(localeId: String) async throws {
    let locale = Locale(identifier: localeId)
    rlog("[T1] 准备开始：请求语言 \(localeId)")

    // 报告哪些内容要（文字 + 可能的话字级时间戳）
    // fastResults：偏向响应速度（更快出字、准确率略降）；
    // 不加它时实测会把前十几秒音频攒起来批量出字，实时文字会明显滞后。
    let transcriber = SpeechTranscriber(
      locale: locale,
      transcriptionOptions: [],
      reportingOptions: [.volatileResults, .fastResults],
      attributeOptions: []
    )
    self.transcriber = transcriber
    rlog("[T2] SpeechTranscriber 已创建：\(locale.identifier)")

    let supported = await SpeechTranscriber.supportedLocales
    let supportedMatch = supported.contains {
      $0.identifier == locale.identifier || $0.identifier == localeId
    }
    rlog("[T2] 设备支持语言 \(supported.count) 个，本次语言是否在支持列表=\(supportedMatch)")

    // 语言资源：中英文一般已随系统装好，没装才下载
    //
    // 【诊断·只读】资源生命周期时间线：每个阶段记一帧完整预留列表。
    // 只读观测，不改变申请逻辑本身。
    await recordReservationFrame(stage: "A_申请前", localeId: localeId)

    // 【A 方案】申请前先清掉本功能的历史残留，腾出名额。
    // 只动「在待释放清单里、没有任务在用、不在保护清单、也不是本次要用的」。
    await reconcileHistoricalReservations(
      reason: "申请前清理",
      keeping: [cid(localeId)]
    )

    let maxReservedNow = await AssetInventory.maximumReservedLocales
    let reservedBefore = await AssetInventory.reservedLocales
    rlog("[T1] 申请前 已预留 \(reservedBefore.count)/\(maxReservedNow)")

    do {
      if let downloader = try await AssetInventory.assetInstallationRequest(
        supporting: [transcriber]
      ) {
        rlog("[T1] 资源申请已受理，需要下载语言包，开始下载…")
        try await downloader.downloadAndInstall()
        rlog("[T1] ✅ 语言包下载完成")
      } else {
        rlog("[T1] ✅ 资源申请成功：无需下载，语言包已就绪")
      }
    } catch {
      rlog("[T1] ❌ 资源申请失败：\(error.localizedDescription)（\(error)）")
      throw error
    }

    let reservedAfter = await AssetInventory.reservedLocales
    rlog("[T1] 申请后 已预留 \(reservedAfter.count)/\(maxReservedNow)：\(reservedAfter.map { $0.identifier }.joined(separator: ", "))")

    // 能走到这里说明申请没有抛出 Too many allocated locales —— 名额已经占上了，
    // 立刻登记，保证后面每个结束路径都知道该归还谁。
    noteReserved(localeId)

    await recordReservationFrame(stage: "B_申请后", localeId: localeId)

    let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
    guard let format else {
      throw NSError(
        domain: "voicebrain.speech", code: -1,
        userInfo: [NSLocalizedDescriptionKey: "这个语言在当前设备上没有可用的识别格式"]
      )
    }
    analyzerFormat = format
    rlog("[T2] 识别格式=\(format.sampleRate)Hz \(format.channelCount)声道 类型=\(format.commonFormat.rawValue) 交错=\(format.isInterleaved)")
    if let legacy = AVAudioFormat(
      standardFormatWithSampleRate: format.sampleRate,
      channels: format.channelCount
    ), legacy.sampleRate != format.sampleRate || legacy.channelCount != format.channelCount
      || legacy.commonFormat != format.commonFormat
    {
      converter = AVAudioConverter(from: legacy, to: format)
    }

    let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
    inputContinuation = continuation

    let analyzer = SpeechAnalyzer(modules: [transcriber])
    self.analyzer = analyzer
    rlog("[T3] SpeechAnalyzer 已创建")

    // 结果监听：volatile 覆盖显示，final 追加
    resultsTask = Task { [weak self] in
      guard let self else { return }
      do {
        for try await caseResult in transcriber.results {
          let text = String(caseResult.text.characters)
          self.asrResultCount += 1
          if self.asrResultCount <= 3 || self.asrResultCount % 20 == 0 {
            rlog("[T5] 识别结果 #\(self.asrResultCount) final=\(caseResult.isFinal) 字数=\(text.count)")
          }
          if caseResult.isFinal {
            self.finalizedText += text
            self.volatileText = ""
          } else {
            self.volatileText = text
          }
          // 【延迟测量】出字时刻 vs 已送入音频时长：两者差越小说明越实时
          let now = CACurrentMediaTime() - self.startedAt
          self.rlog(
            String(
              format: "[LAT] 出字第%d条 实际经过=%.2fs 已送入音频=%.2fs 落后=%.2fs 字数=%d",
              self.asrResultCount, now, self.fedSeconds, now - self.fedSeconds, text.count
            )
          )
          self.pushText()
        }
        rlog("[T5] 识别结果流已结束")
      } catch {
        rlog("[T5] ❌ 识别结果流中断：\(error.localizedDescription)")
        self.pushError("识别流中断：\(error.localizedDescription)")
      }
    }

    // 心跳：每 5 秒打印一次"识别器收到了多少、吐了几条"，用来区分
    // 「音频根本没进去」和「进去了但识别器不吐字」。
    heartbeatTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 5 * 1_000_000_000)
        guard let self, self.running else { return }
        let totalSec = String(format: "%.0f", self.fedSeconds)
        self.rlog("[T5] 等待识别结果：已送入 \(self.feedYieldCount) 块/\(totalSec)s，已收到 \(self.asrResultCount) 条")
      }
    }

    // 必须在喂音频之前启动（用 sequence 形式，内部自己消费）
    do {
      try await analyzer.start(inputSequence: stream)
      rlog("[T3] ✅ SpeechAnalyzer.start 成功")
    } catch {
      rlog("[T3] ❌ SpeechAnalyzer.start 失败：\(error.localizedDescription)")
      throw error
    }
  }

  private func startCapture(writingTo url: URL) async throws {
    let session = AVCaptureSession()
    session.beginConfiguration()

    guard let device = AVCaptureDevice.default(for: .audio) else {
      throw NSError(
        domain: "voicebrain.capture", code: -2,
        userInfo: [NSLocalizedDescriptionKey: "找不到麦克风"]
      )
    }
    let input = try AVCaptureDeviceInput(device: device)
    guard session.canAddInput(input) else {
      throw NSError(
        domain: "voicebrain.capture", code: -3,
        userInfo: [NSLocalizedDescriptionKey: "无法接入麦克风"]
      )
    }
    session.addInput(input)

    let output = AVCaptureAudioDataOutput()
    output.setSampleBufferDelegate(self, queue: captureQueue)
    guard session.canAddOutput(output) else {
      throw NSError(
        domain: "voicebrain.capture", code: -4,
        userInfo: [NSLocalizedDescriptionKey: "无法接入音频输出"]
      )
    }
    session.addOutput(output)

    session.commitConfiguration()
    session.startRunning()

    captureSession = session
    audioOutput = output
  }

  // ─────────────────────────── 音频转发 ───────────────────────────

  /// CMSampleBuffer（麦克风原始数据）→ AnalyzerInput + 写文件
  fileprivate func handleAudioBuffer(_ sampleBuffer: CMSampleBuffer) {
    guard running else { return }

    feedFrameCount += 1
    if feedFrameCount == 1 {
      rlog("[T4] 收到第 1 块音频：本块 \(CMSampleBufferGetNumSamples(sampleBuffer)) 帧")
    }

    // ① 先写文件：原始采样直接交给系统编码器，不做二次格式转换
    writeAudio(sampleBuffer)

    // ② 再转成识别器要的格式喂进去
    guard let analyzerFormat else {
      rlog("[T4] ❌ 没有识别格式，帧无法送入识别器")
      return
    }
    guard let pcm = pcmBuffer(from: sampleBuffer, format: analyzerFormat) else {
      convertFailCount += 1
      if convertFailCount == 1 || convertFailCount % 100 == 0 {
        rlog("[T4] ❌ 格式转换失败累计 \(convertFailCount) 次，帧没有送入识别器")
      }
      return
    }
    inputContinuation?.yield(AnalyzerInput(buffer: pcm))
    feedYieldCount += 1
    fedSeconds += Double(pcm.frameLength) / analyzerFormat.sampleRate
    let bucket = Int(fedSeconds / 5)
    if feedYieldCount <= 3 || bucket != lastFeedLogBucket {
      lastFeedLogBucket = bucket
      let blockSec = String(format: "%.2f", Double(pcm.frameLength) / analyzerFormat.sampleRate)
      let totalSec = String(format: "%.1f", fedSeconds)
      rlog("[T4] 已送入识别器 \(feedYieldCount) 块，本块 \(pcm.frameLength) 帧(\(blockSec)s)，累计 \(totalSec)s，转换失败 \(convertFailCount)")
    }
    // 【延迟测量】每秒一次：实际经过多久、音频送进去多久，差就是送帧是否落后
    let elapsed = CACurrentMediaTime() - startedAt
    let latBucket = Int(elapsed)
    if latBucket != lastLatBucket {
      lastLatBucket = latBucket
      rlog(
        String(
          format: "[LAT] 推进 实际=%.2fs 已送入=%.2fs 落后=%.2fs 块时长=%.3fs",
          elapsed, fedSeconds, elapsed - fedSeconds, Double(pcm.frameLength) / analyzerFormat.sampleRate
        )
      )
    }
  }

  /// 把麦克风采样写成 m4a(AAC)。
  ///
  /// 在采集队列上串行调用，帧顺序和时序由采集队列本身保证。
  /// 用 AVAssetWriter 而不是 AVAudioFile —— 后者往 m4a 里写 AAC 会报 !dat。
  private func writeAudio(_ sampleBuffer: CMSampleBuffer) {
    guard let url = audioFileURL, !finishedAudio else { return }

    do {
      if assetWriter == nil {
        guard let fmt = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)
        else { return }

        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let settings: [String: Any] = [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVSampleRateKey: asbd.pointee.mSampleRate,
          AVNumberOfChannelsKey: Int(asbd.pointee.mChannelsPerFrame),
          AVEncoderBitRateKey: 128_000,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
          pushErrorOnce("音频保存出错：无法建立写入通道")
          return
        }
        writer.add(input)
        writer.startWriting()
        // 时间轴从 0 开始，并且按「已经写了多少帧」自己算时间戳，
        // 这样暂停再继续、或者采集重启导致时间戳跳变时，文件仍是连续的。
        writer.startSession(atSourceTime: .zero)
        assetWriter = writer
        writerInput = input
        audioSampleRate = asbd.pointee.mSampleRate
        appendCount = 0
        appendSkipCount = 0
        rlog("[T4] 写入器已创建：\(asbd.pointee.mSampleRate)Hz \(Int(asbd.pointee.mChannelsPerFrame))声道")
      }

      if let input = writerInput, input.isReadyForMoreMediaData {
        if let timed = retimed(sampleBuffer) {
          input.append(timed)
          writtenFrames += Int64(CMSampleBufferGetNumSamples(sampleBuffer))
          appendCount += 1
        } else {
          appendSkipCount += 1
        }
      } else {
        appendSkipCount += 1
      }
    } catch {
      // 写文件失败不影响识别，但要让用户知道音频可能没存下
      pushErrorOnce("音频保存出错：\(error.localizedDescription)")
    }
  }

  /// 把采集缓冲的时间戳改写成「按文件已写帧数」的连续时间轴。
  private func retimed(_ sb: CMSampleBuffer) -> CMSampleBuffer? {
    let rate = audioSampleRate > 0 ? audioSampleRate : 48000
    var dur = CMSampleBufferGetDuration(sb)
    if !dur.isValid || dur.seconds <= 0 {
      dur = CMTime(value: Int64(CMSampleBufferGetNumSamples(sb)), timescale: CMTimeScale(rate))
    }
    var timing = CMSampleTimingInfo(
      duration: dur,
      presentationTimeStamp: CMTime(value: writtenFrames, timescale: CMTimeScale(rate)),
      decodeTimeStamp: .invalid
    )
    var out: CMSampleBuffer?
    CMSampleBufferCreateCopyWithNewTiming(
      allocator: kCFAllocatorDefault,
      sampleBuffer: sb,
      sampleTimingEntryCount: 1,
      sampleTimingArray: &timing,
      sampleBufferOut: &out
    )
    return out
  }

  private func pushErrorOnce(_ message: String) {
    if audioWriteFailed { return }
    audioWriteFailed = true
    pushError(message)
  }

  /// 收尾：把已写入的帧真正落盘。必须在最后一帧 append 之后调用。
  private func finishAudioWriting() async {
    guard let writer = assetWriter, let input = writerInput else {
      rlog("[T4] 收尾：没有写入器，本次没有音频被写入")
      return
    }
    finishedAudio = true
    input.markAsFinished()
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      writer.finishWriting { cont.resume() }
    }
    let status = writer.status
    rlog("[T4] 收尾：写入器状态=\(status.rawValue)，追加 \(appendCount) 块，跳过 \(appendSkipCount) 块")
    if let err = writer.error {
      rlog("[T4] ❌ 写入器报错：\(err.localizedDescription)")
    }
    if status == .failed {
      pushErrorOnce("音频保存出错：\(writer.error?.localizedDescription ?? "写入结束失败")")
    }
    if let url = audioFileURL,
       let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    {
      rlog("[T4] 收尾：文件大小=\(size) 字节")
    }
    assetWriter = nil
    writerInput = nil
  }

  /// 重采样器必须全程复用：它内部带状态，每块新建会在块边界把音频切断，
  /// 表现就是"能出字但错字多"。
  private var feedConverter: AVAudioConverter?
  private var feedConverterSource: AVAudioFormat?
  /// 写文件记账：追加成功/跳过的块数，用来判断文件是不是没写进去
  private var appendCount = 0
  private var appendSkipCount = 0
  /// 已写进文件的采样帧数。文件时间轴按它自己算，暂停再继续也不会断/跳
  private var writtenFrames: Int64 = 0
  private var audioSampleRate: Double = 0

  private func pcmBuffer(
    from sampleBuffer: CMSampleBuffer,
    format: AVAudioFormat
  ) -> AVAudioPCMBuffer? {
    guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)
    else { return nil }

    let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
    guard frames > 0 else { return nil }

    // 必须按采样缓冲自己的格式描述来建，不能假定是浮点：
    // 麦克风采集默认给的是 16 位整数、交错，按浮点解读会把数据变成噪声，
    // 表现就是"不报错但一个字都不出"。
    guard let sourceFormat = AVAudioFormat(streamDescription: asbd) else { return nil }

    guard let sourceBuffer = AVAudioPCMBuffer(
      pcmFormat: sourceFormat,
      frameCapacity: frames
    ) else { return nil }
    sourceBuffer.frameLength = frames

    do {
      try CMSampleBufferCopyPCMDataIntoAudioBufferList(
        sampleBuffer,
        at: 0,
        frameCount: Int32(frames),
        into: sourceBuffer.mutableAudioBufferList
      )
    } catch {
      return nil
    }

    // 只有格式完全一致（含浮点/整数、是否交错）才能直接交给识别器
    if sourceFormat.sampleRate == format.sampleRate,
       sourceFormat.channelCount == format.channelCount,
       sourceFormat.commonFormat == format.commonFormat,
       sourceFormat.isInterleaved == format.isInterleaved
    {
      return sourceBuffer
    }

    let conv: AVAudioConverter
    if let cached = feedConverter, let cachedSource = feedConverterSource,
       cachedSource.sampleRate == sourceFormat.sampleRate,
       cachedSource.channelCount == sourceFormat.channelCount,
       cachedSource.commonFormat == sourceFormat.commonFormat,
       cachedSource.isInterleaved == sourceFormat.isInterleaved
    {
      conv = cached
    } else if let fresh = AVAudioConverter(from: sourceFormat, to: format) {
      feedConverter = fresh
      feedConverterSource = sourceFormat
      conv = fresh
      rlog("[T4] 重采样器已创建：\(sourceFormat.sampleRate)Hz→\(format.sampleRate)Hz，全程复用")
    } else {
      return nil
    }
    let ratio = format.sampleRate / sourceFormat.sampleRate
    let outCapacity = AVAudioFrameCount(Double(frames) * ratio) + 1024
    guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outCapacity) else {
      return nil
    }

    var fed = false
    var convError: NSError?
    conv.convert(to: out, error: &convError) { _, status in
      if fed {
        status.pointee = .noDataNow
        return nil
      }
      fed = true
      status.pointee = .haveData
      return sourceBuffer
    }
    return convError == nil ? out : nil
  }

  // ─────────────────────────── 推送文本给 Dart ───────────────────────────

  private func pushText() {
    pushTextCount += 1
    if pushTextCount <= 3 || pushTextCount % 20 == 0 {
      rlog("[T6] 推给 Flutter 第\(pushTextCount)次：已定稿字数=\(finalizedText.count) 临时字数=\(volatileText.count)")
    }
    let snapshot: [String: Any] = [
      "finalized": finalizedText,
      "volatile": volatileText,
      "locale": analyzerLocale,
    ]
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(snapshot)
    }
  }

  private func pushError(_ message: String) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(["error": message])
    }
  }

  // ─────────────────────────── 停止 ───────────────────────────

  private func stop(result: @escaping FlutterResult) {
    guard running else {
      // 暂停状态下点结束：识别已经收了，但文件还没收尾，必须收尾再返回，
      // 否则文件没有索引，详情页会打不开。
      Task {
        await self.captureQueueBarrier()
        await self.finishAudioWriting()
        let text = self.finalizedText
        self.cleanUp()
        result(["text": text])
      }
      return
    }
    running = false
    heartbeatTask?.cancel()
    heartbeatTask = nil

    // 先停采集：避免继续往已关闭的流里写
    captureQueue.async { [weak self] in
      self?.captureSession?.stopRunning()
    }
    inputContinuation?.finish()
    inputContinuation = nil

    Task {
      // 等识别器把最后一段吐完（否则结尾一句会丢）
      if let analyzer = self.analyzer {
        do {
          try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
          // 收尾失败不阻塞保存
        }
      }
      self.rlog("[T5] 收尾完成：共送入 \(self.feedYieldCount) 块/\(String(format: "%.0f", self.fedSeconds))s，共收到 \(self.asrResultCount) 条结果")
      resultsTask?.cancel()
      resultsTask = nil

      // 等文件写完：先把采集队列里残留的帧排空，再收尾写入器
      await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        self.captureQueue.async { cont.resume() }
      }
      await self.finishAudioWriting()

      let text = self.finalizedText
      self.cleanUp()

      // 【A 方案】正常停止：归还本次占用的预留（最后一个使用者才真释放）
      let stoppedLocale = self.analyzerLocale
      self.analyzerLocale = ""
      await self.releaseReservation(stoppedLocale, reason: "正常停止")

      // 【诊断·只读】停止后两个时间点：立即 + 等 10 秒
      // 用来回答"结束录音后这些预留语言是否自动消失"。
      await self.recordReservationFrame(stage: "C_停止后立即", localeId: "")
      try? await Task.sleep(nanoseconds: 10 * 1_000_000_000)
      await self.recordReservationFrame(stage: "D_停止后10秒", localeId: "")

      result(["text": text])
    }
  }

  /// 暂停：停采集、收识别，但**保留**正在写的音频文件，继续时接着写同一个文件。
  ///
  /// 之前暂停走的是 cancel()，里面 cancelWriting() 会让文件失去索引，
  /// 表现为"转写稿正常，但这段录音打不开"。
  private func pause() {
    guard running else { return }
    running = false
    heartbeatTask?.cancel()
    heartbeatTask = nil

    captureQueue.async { [weak self] in
      self?.captureSession?.stopRunning()
      self?.captureSession = nil
      self?.audioOutput = nil
    }
    inputContinuation?.finish()
    inputContinuation = nil

    let pausedAnalyzer = analyzer
    analyzer = nil
    transcriber = nil
    resultsTask?.cancel()
    resultsTask = nil

    let pausedLocale = analyzerLocale
    analyzerLocale = ""

    Task {
      try? await pausedAnalyzer?.finalizeAndFinishThroughEndOfInput()
      // 这里故意不 cancelWriting、不清 assetWriter：文件要能接着写
      if !pausedLocale.isEmpty {
        await self.releaseReservation(pausedLocale, reason: "暂停")
      }
      self.rlog("[T4] 已暂停：文件保留，已写入 \(self.writtenFrames) 帧")
    }
  }

  /// 等采集队列里的残留帧全部处理完（保证最后一帧也写进文件）。
  private func captureQueueBarrier() async {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      captureQueue.async { cont.resume() }
    }
  }

  private func cancel() {
    running = false
    heartbeatTask?.cancel()
    heartbeatTask = nil
    captureQueue.async { [weak self] in
      self?.captureSession?.stopRunning()
    }
    inputContinuation?.finish()
    inputContinuation = nil
    resultsTask?.cancel()
    resultsTask = nil

    // 先把引用抓出来，因为 cleanUp() 会把它置空
    let cancelLocale = analyzerLocale
    let cancelAnalyzer = analyzer
    analyzerLocale = ""

    Task {
      try? await cancelAnalyzer?.finalizeAndFinishThroughEndOfInput()
      // 取消的这段录音不要了，写入器直接丢弃
      self.assetWriter?.cancelWriting()
      // 【A 方案】用户取消（含暂停）同样要归还
      await self.releaseReservation(cancelLocale, reason: "用户取消录音")
    }
    cleanUp()
  }

  private func cleanUp() {
    captureSession = nil
    audioOutput = nil
    analyzer = nil
    transcriber = nil
    converter = nil
    feedConverter = nil
    feedConverterSource = nil
    inputContinuation = nil
    assetWriter = nil
    writerInput = nil
    finishedAudio = true
    finalizedText = ""
    volatileText = ""
  }

  // ──────────────────── 离线识别包（语言资源）准备 ────────────────────
  //
  // 为什么要有这一套：SpeechTranscriber 的中文模型不是系统听写那份，
  // 必须由 App 自己经 AssetInventory 下载（几百兆）。本工程以前是
  // 「按下录音那一刻才申请下载」，结果是首次录音时麦克风已经停了、
  // 却在干等下载，那段话直接丢了。
  //
  // 现在的约定：
  //   1) 冷启动就查一次、没装才开始下（装了立刻返回，绝不重复下载）
  //   2) 下载过程中的进度经事件通道推给 Dart，界面显示进度条并挡住录音
  //   3) 同一个安装任务全局只有一个，重复调用复用，不会并发下两份

  private func emitAsset(_ payload: [String: Any]) {
    DispatchQueue.main.async { [weak self] in
      self?.assetEvents.sink?(payload)
    }
  }

  private func ensureAssetsReady(localeId: String, result: @escaping FlutterResult) {
    Task { @MainActor in
      // 已经在装了：等同一个任务，不另起一份
      if let inFlight = self.assetTask {
        do {
          try await inFlight.value
          result("ready")
        } catch {
          result(self.assetFailure(error))
        }
        return
      }

      let work = Task { try await self.runAssetInstall(localeId: localeId) }
      self.assetTask = work
      do {
        try await work.value
        self.assetTask = nil
        result("ready")
      } catch {
        self.assetTask = nil
        self.emitAsset(["phase": "failed", "fraction": 0.0, "detail": "\(error)"])
        result(self.assetFailure(error))
      }
    }
  }

  private func assetFailure(_ error: Error) -> FlutterError {
    FlutterError(
      code: "asset_failed",
      message: "离线语音识别包下载失败：\(error.localizedDescription)",
      details: "\(error)"
    )
  }

  private func runAssetInstall(localeId: String) async throws {
    rlog("[ASSET] 开始检查语言资源：\(localeId)")

    // ① 先查已装：装了就到此为止，不发起任何下载
    let installed = await SpeechTranscriber.installedLocales
    if installed.contains(where: { sameLocale($0.identifier, localeId) }) {
      rlog("[ASSET] 已安装，跳过下载")
      emitAsset(["phase": "ready", "fraction": 1.0, "source": "installed"])
      return
    }

    emitAsset(["phase": "checking", "fraction": 0.0, "source": "none"])

    // ② 没装：走苹果唯一指定的安装入口
    let locale = Locale(identifier: localeId)
    let transcriber = SpeechTranscriber(
      locale: locale,
      transcriptionOptions: [],
      reportingOptions: [],
      attributeOptions: []
    )
    let supported = await SpeechTranscriber.supportedLocales
    guard supported.contains(where: { sameLocale($0.identifier, localeId) }) else {
      throw NSError(
        domain: "voicebrain.speech", code: -2,
        userInfo: [NSLocalizedDescriptionKey: "这台设备不支持 \(localeId) 的端侧识别"]
      )
    }

    guard let request = try await AssetInventory.assetInstallationRequest(
      supporting: [transcriber]
    ) else {
      // 返回 nil 表示苹果认为本机已就绪，无需下载
      rlog("[ASSET] 苹果判定无需下载，直接可用")
      emitAsset(["phase": "ready", "fraction": 1.0, "source": "installed"])
      return
    }

    noteReserved(localeId)
    let progress = request.progress
    rlog("[ASSET] 需要下载，总大小 \(progress.totalUnitCount) 单位")

    emitAsset([
      "phase": "downloading",
      "fraction": progress.fractionCompleted,
      "source": "download",
      "totalUnits": progress.totalUnitCount,
    ])
    assetProgressTimer?.invalidate()
    assetProgressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      self?.emitAsset([
        "phase": "downloading",
        "fraction": progress.fractionCompleted,
        "source": "download",
        "totalUnits": progress.totalUnitCount,
      ])
    }
    defer {
      assetProgressTimer?.invalidate()
      assetProgressTimer = nil
    }

    try await request.downloadAndInstall()
    rlog("[ASSET] ✅ 下载安装完成")
    emitAsset(["phase": "ready", "fraction": 1.0, "source": "download"])
  }
}

/// 语言资源进度的事件宿主。单独一个对象，避免和实时文字通道抢 sink。
@available(iOS 26.0, *)
final class SpeechAssetStreamHandler: NSObject, FlutterStreamHandler {
  var sink: FlutterEventSink?

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

// ─────────────────────────── 代理 ───────────────────────────

@available(iOS 26.0, *)
extension SpeechAnalyzerBridge: AVCaptureAudioDataOutputSampleBufferDelegate {
  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    handleAudioBuffer(sampleBuffer)
  }
}

@available(iOS 26.0, *)
extension SpeechAnalyzerBridge: FlutterStreamHandler {
  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

// ─────────────────────────── 老系统的兜底 ───────────────────────────

/// iOS 26 以下：明确告诉 Dart 侧"不支持"，让它走 whisper 兜底或提示用户。
///
/// 注意：这里**不能**引用 SpeechTranscriber / AssetInventory 等 iOS 26 API，
/// 否则整个文件在低版本 SDK 下编译不过。
final class SpeechAnalyzerUnavailable {
  static let shared = SpeechAnalyzerUnavailable()

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "voicebrain/speech_analyzer",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isSupported":
        result(false)
      case "requestPermission":
        SFSpeechRecognizer.requestAuthorization { status in
          result(status == .authorized)
        }
      case "locales":
        result([String]())
      default:
        result(
          FlutterError(
            code: "unsupported",
            message: "这台设备的系统版本低于 iOS 26，用不了苹果新识别引擎",
            details: nil
          )
        )
      }
    }
  }
}
