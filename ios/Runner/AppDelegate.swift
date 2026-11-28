import CryptoKit
import DeviceCheck
import Flutter
import Security
import StoreKit
import UIKit

/// 向苹果实时核实“当前有没有有效订阅”。
///
/// 只读 Transaction.currentEntitlements，不弹登录框、不打扰用户；
/// 试用期内也算有效订阅（试用是订阅的一部分）。
final class StoreKitBridge {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "voicebrain/storekit",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "activeSubscriptions":
        Task {
          let ids = await StoreKitBridge.activeSubscriptions()
          DispatchQueue.main.async { result(ids) }
        }
      case "trialStart":
        result(StoreKitBridge.trialStartMs())
      case "setTrialStart":
        if let ms = (call.arguments as? NSNumber)?.intValue {
          StoreKitBridge.setTrialStartMs(ms)
          result(true)
        } else {
          result(
            FlutterError(
              code: "bad_args",
              message: "setTrialStart expects milliseconds",
              details: nil
            )
          )
        }
      case "deviceToken":
        result(StoreKitBridge.deviceToken())
      case "setDeviceToken":
        if let t = call.arguments as? String {
          StoreKitBridge.setDeviceToken(t)
          result(true)
        } else {
          result(
            FlutterError(
              code: "bad_args",
              message: "setDeviceToken expects string",
              details: nil
            )
          )
        }
      case "entitlementJWS":
        Task {
          let jws = await StoreKitBridge.entitlementJWS()
          DispatchQueue.main.async { result(jws) }
        }
      case "entitlementState":
        Task {
          let state = await StoreKitBridge.entitlementState()
          DispatchQueue.main.async { result(state) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - 试用起点（Keychain）

  /// 试用起点存在 Keychain，卸载重装不会被抹掉：
  /// 只有第一次装的人能拿到 7 天，回头客不再白拿一次。
  private static let trialService = "com.lennywang1331.voicebrain.trial"
  private static let trialAccount = "first_launch_at"

  static func trialStartMs() -> Int? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: trialService,
      kSecAttrAccount as String: trialAccount,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess,
          let data = item as? Data,
          let text = String(data: data, encoding: .utf8),
          let ms = Int(text) else { return nil }
    return ms
  }

  static func setTrialStartMs(_ ms: Int) {
    let base: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: trialService,
      kSecAttrAccount as String: trialAccount,
    ]
    SecItemDelete(base as CFDictionary)
    var add = base
    add[kSecValueData as String] = Data(String(ms).utf8)
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    SecItemAdd(add as CFDictionary, nil)
  }

  // MARK: - 设备令牌（服务器发的，Keychain 存）

  private static let deviceService = "com.lennywang1331.voicebrain.device"
  private static let deviceAccount = "relay_token"

  static func deviceToken() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: deviceService,
      kSecAttrAccount as String: deviceAccount,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
          let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func setDeviceToken(_ token: String) {
    let base: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: deviceService,
      kSecAttrAccount as String: deviceAccount,
    ]
    SecItemDelete(base as CFDictionary)
    var add = base
    add[kSecValueData as String] = Data(token.utf8)
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    SecItemAdd(add as CFDictionary, nil)
  }

  /// 当前有效订阅的签名交易（JWS），上交给中继验签用
  static func entitlementJWS() async -> String? {
    for await item in Transaction.currentEntitlements {
      guard case .verified(let tx) = item else { continue }
      guard tx.productType == .autoRenewable else { continue }
      if tx.revocationDate != nil { continue }
      return item.jwsRepresentation
    }
    return nil
  }

  /// 会员判定的三值答复：active / none / unknown。
  ///
  /// none 只在「以前有过交易、但现在没有有效订阅」时给，
  /// 空列表且从无交易记录一律算 unknown（本次没答复），避免把新机误判成未付费。
  static func entitlementState() async -> [String: Any] {
    var ids: [String] = []
    for await item in Transaction.currentEntitlements {
      guard case .verified(let tx) = item else { continue }
      guard tx.productType == .autoRenewable else { continue }
      if tx.revocationDate != nil { continue }
      ids.append(tx.productID)
    }
    if !ids.isEmpty {
      return ["state": "active", "ids": ids]
    }
    var hadHistory = false
    for await item in Transaction.all {
      guard case .verified(let tx) = item else { continue }
      if tx.productType == .autoRenewable {
        hadHistory = true
        break
      }
    }
    return ["state": hadHistory ? "none" : "unknown", "ids": ids]
  }

  /// 当前仍有效的自动续订订阅商品 id
  static func activeSubscriptions() async -> [String] {
    var ids: [String] = []
    for await item in Transaction.currentEntitlements {
      guard case .verified(let tx) = item else { continue }
      guard tx.productType == .autoRenewable else { continue }
      if tx.revocationDate != nil { continue }
      // currentEntitlements 本身已经排除了过期和退订的，这里只再挡一次退款撤销
      ids.append(tx.productID)
    }
    return ids
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // 苹果原生 SpeechAnalyzer（iOS 26 起才有）——录音与转写同步。
    //
    // 这里必须走 registrar 拿 messenger：FlutterImplicitEngineBridge 本身
    // 不直接暴露 binaryMessenger，只有 pluginRegistry 能给出 registrar。
    guard let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "VoiceBrainSpeechAnalyzer"
    ) else {
      return
    }
    let messenger = registrar.messenger()

    if #available(iOS 26.0, *) {
      SpeechAnalyzerBridge.shared.register(with: messenger)
    } else {
      SpeechAnalyzerUnavailable.shared.register(with: messenger)
    }

    // 订阅状态核实（StoreKit 2）：冷启动时问一次苹果，不靠本地记忆
    if let storeRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "VoiceBrainStoreKit"
    ) {
      StoreKitBridge.register(with: storeRegistrar.messenger())
    }

    // 待办写入系统日历（EventKit）：用户点按钮才调用
    if let calendarRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "VoiceBrainCalendar"
    ) {
      CalendarBridge.shared.register(with: calendarRegistrar.messenger())
    }

    // 设备证明（App Attest）：登记与给请求盖章
    if let attestRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "VoiceBrainAttest"
    ) {
      AttestBridge.register(with: attestRegistrar.messenger())
    }
  }
}

import EventKit
import Flutter
import UIKit

/// 把待办写进系统日历（用户点按钮才写，默认不写）。
///
/// 只申请「写入」权限（iOS 17+ 的 write-only），不读用户已有日程，
/// 免得碰隐私。写入目标用系统默认日历，用户可在日历 App 里自己删。
final class CalendarBridge {
  static let shared = CalendarBridge()
  private let store = EKEventStore()
  private var registered = false

  func register(with messenger: FlutterBinaryMessenger) {
    guard !registered else { return }
    registered = true

    let channel = FlutterMethodChannel(
      name: "voicebrain/calendar",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "addEvent":
        let args = call.arguments as? [String: Any] ?? [:]
        let title = (args["title"] as? String) ?? ""
        let notes = (args["notes"] as? String) ?? ""
        let startMs = (args["startMs"] as? NSNumber)?.int64Value ?? 0
        self.addEvent(title: title, notes: notes, startMs: startMs, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func addEvent(
    title: String,
    notes: String,
    startMs: Int64,
    result: @escaping FlutterResult
  ) {
    requestWriteAccess { granted in
      guard granted else {
        result("denied")
        return
      }
      guard let calendar = self.store.defaultCalendarForNewEvents else {
        result("no_calendar")
        return
      }

      let event = EKEvent(eventStore: self.store)
      event.calendar = calendar
      event.title = title
      if !notes.isEmpty { event.notes = notes }

      let start: Date
      if startMs > 0 {
        start = Date(timeIntervalSince1970: Double(startMs) / 1000.0)
      } else {
        // 没填时间：默认排在下一个整点
        let now = Date()
        let cal = Calendar.current
        start = cal.date(
          bySetting: .minute, value: 0,
          of: now.addingTimeInterval(3600)
        ) ?? now.addingTimeInterval(3600)
      }
      event.startDate = start
      // 待办默认 1 小时，用户可以事后在日历里改
      event.endDate = start.addingTimeInterval(3600)
      // 提前 10 分钟提醒，待办本来就该有人提醒
      event.addAlarm(EKAlarm(relativeOffset: -600))

      do {
        try self.store.save(event, span: .thisEvent, commit: true)
        result("added")
      } catch {
        result("failed")
      }
    }
  }

  private func requestWriteAccess(completion: @escaping (Bool) -> Void) {
    let status = EKEventStore.authorizationStatus(for: .event)
    if #available(iOS 17.0, *) {
      switch status {
      case .fullAccess, .writeOnly:
        completion(true)
      case .denied, .restricted:
        completion(false)
      default:
        store.requestWriteOnlyAccessToEvents { granted, _ in
          DispatchQueue.main.async { completion(granted) }
        }
      }
    } else {
      switch status {
      case .authorized:
        completion(true)
      case .denied, .restricted:
        completion(false)
      default:
        store.requestAccess(to: .event) { granted, _ in
          DispatchQueue.main.async { completion(granted) }
        }
      }
    }
  }
}

/// 设备证明（App Attest）。
///
/// 第二次审批 B1/H1/H5 定稿：
/// - 证明先存钥匙串临时区，再上报；服务器没成功也保留，下次开机重投
/// - 钥匙号 / 证明 / 已备案 三个状态分开存
/// - 调 AI 时不再要随机串，直接对请求内容算摘要盖章
final class AttestBridge {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "voicebrain/attest",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "supported":
        result(DCAppAttestService.shared.isSupported)
      case "keyId":
        result(AttestBridge.keyId())
      case "registeredKeyId":
        result(AttestBridge.registeredKeyId())
      case "pending":
        result(AttestBridge.pending())
      case "savePending":
        AttestBridge.savePending(call: call, result: result)
      case "clearPending":
        AttestBridge.delete(AttestBridge.pendingAccount)
        result(true)
      case "markRegistered":
        AttestBridge.markRegistered()
        result(true)
      case "clearKey":
        AttestBridge.delete(AttestBridge.keyAccount)
        AttestBridge.delete(AttestBridge.pendingAccount)
        result(true)
      case "clear":
        AttestBridge.delete(AttestBridge.keyAccount)
        AttestBridge.delete(AttestBridge.pendingAccount)
        AttestBridge.delete(AttestBridge.registeredAccount)
        result(true)
      case "generateKey":
        AttestBridge.generateKey(result: result)
      case "attest":
        AttestBridge.attest(call: call, result: result)
      case "assert":
        AttestBridge.assert(call: call, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - 钥匙串

  private static let service = "com.lennywang1331.voicebrain.attest"
  private static let keyAccount = "key_id"
  private static let pendingAccount = "pending"
  private static let registeredAccount = "registered"

  private static func read(_ account: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
          let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private static func write(_ account: String, _ value: String) {
    let base: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    SecItemDelete(base as CFDictionary)
    var add = base
    add[kSecValueData as String] = Data(value.utf8)
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    SecItemAdd(add as CFDictionary, nil)
  }

  private static func delete(_ account: String) {
    let base: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    SecItemDelete(base as CFDictionary)
  }

  static func keyId() -> String? {
    read(keyAccount)
  }

  static func registeredKeyId() -> String? {
    guard read(registeredAccount) == "1" else { return nil }
    return keyId()
  }

  static func markRegistered() {
    write(registeredAccount, "1")
  }

  // MARK: - 已盖章但没报成功的证明（临时区）

  static func pending() -> [String: Any]? {
    guard let raw = read(pendingAccount) else { return nil }
    let parts = raw.split(separator: "\n", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    return [
      "key_id": String(parts[0]),
      "attestation": String(parts[1]),
      "nonce": String(parts[2]),
    ]
  }

  static func savePending(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard let kid = args["keyId"] as? String,
          let att = args["attestation"] as? String,
          let nonce = args["nonce"] as? String else {
      result(
        FlutterError(
          code: "bad_args",
          message: "savePending expects keyId, attestation, nonce",
          details: nil
        )
      )
      return
    }
    write(pendingAccount, [kid, att, nonce].joined(separator: "\n"))
    result(true)
  }

  // MARK: - 盖章

  static func generateKey(result: @escaping FlutterResult) {
    guard DCAppAttestService.shared.isSupported else {
      result(
        FlutterError(
          code: "unsupported",
          message: "App Attest is not supported on this device",
          details: nil
        )
      )
      return
    }
    if let existing = keyId() {
      result(existing)
      return
    }
    DCAppAttestService.shared.generateKey { keyId, error in
      DispatchQueue.main.async {
        if let keyId {
          AttestBridge.write(AttestBridge.keyAccount, keyId)
          result(keyId)
        } else {
          result(
            FlutterError(
              code: "key_failed",
              message: error?.localizedDescription ?? "generateKey failed",
              details: nil
            )
          )
        }
      }
    }
  }

  /// 证明：本机生成 32 字节随机串，对它的 SHA256 交给苹果签
  static func attest(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard let kid = args["keyId"] as? String else {
      result(
        FlutterError(
          code: "bad_args",
          message: "attest expects keyId",
          details: nil
        )
      )
      return
    }
    var nonce = Data(count: 32)
    let status = nonce.withUnsafeMutableBytes { buf -> Int32 in
      SecRandomCopyBytes(kSecRandomDefault, 32, buf.baseAddress!)
    }
    guard status == errSecSuccess else {
      result(
        FlutterError(
          code: "nonce_failed",
          message: "random nonce failed",
          details: nil
        )
      )
      return
    }
    let hash = Data(SHA256.hash(data: nonce))
    DCAppAttestService.shared.attestKey(kid, clientDataHash: hash) { data, error in
      DispatchQueue.main.async {
        if let data {
          result([
            "attestation": data.base64EncodedString(),
            "nonce": nonce.base64EncodedString(),
          ])
        } else {
          result(
            FlutterError(
              code: "attest_failed",
              message: error?.localizedDescription ?? "attestKey failed",
              details: nil
            )
          )
        }
      }
    }
  }

  /// 盖章：对请求内容的 SHA256 由芯片签成 assertion（不再要随机串）
  static func assert(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard let kid = args["keyId"] as? String,
          let payload = args["payload"] as? String else {
      result(
        FlutterError(
          code: "bad_args",
          message: "assert expects keyId and payload",
          details: nil
        )
      )
      return
    }
    let hash = Data(SHA256.hash(data: Data(payload.utf8)))
    DCAppAttestService.shared.generateAssertion(kid, clientDataHash: hash) { data, error in
      DispatchQueue.main.async {
        if let data {
          result([
            "assertion": data.base64EncodedString(),
            "hash": hash.base64EncodedString(),
          ])
        } else {
          result(
            FlutterError(
              code: "assert_failed",
              message: error?.localizedDescription ?? "generateAssertion failed",
              details: nil
            )
          )
        }
      }
    }
  }
}
