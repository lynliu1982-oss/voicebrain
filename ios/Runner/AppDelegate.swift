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
      case "entitlementState":
        Task {
          let state = await StoreKitBridge.entitlementState()
          DispatchQueue.main.async { result(state) }
        }
      case "introOffers":
        Task {
          let offers = await StoreKitBridge.introOffers()
          DispatchQueue.main.async { result(offers) }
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

  /// 商店里配的 Introductory Offer（免费试用）。
  ///
  /// 只报事实：有没有试用、多少天、试用结束后多少钱。天数不在代码里写死，
  /// 全部以 App Store Connect 后台配置为准；没配置就返回空字典。
  static func introOffers() async -> [String: Any] {
    var out: [String: Any] = [:]
    let ids = ["annual", "weekly"]
    guard let products = try? await Product.products(for: ids) else { return out }
    for product in products {
      guard let sub = product.subscription,
            let offer = sub.introductoryOffer else { continue }
      let unitValue = offer.period.unit
      let unit: String
      if unitValue == .day {
        unit = "day"
      } else if unitValue == .week {
        unit = "week"
      } else if unitValue == .month {
        unit = "month"
      } else if unitValue == .year {
        unit = "year"
      } else {
        unit = ""
      }
      let modeValue = offer.paymentMode
      let mode: String
      if modeValue == .freeTrial {
        mode = "free"
      } else if modeValue == .payAsYouGo {
        mode = "payAsYouGo"
      } else if modeValue == .payUpFront {
        mode = "payUpFront"
      } else {
        mode = ""
      }
      out[product.id] = [
        "count": offer.period.value,
        "unit": unit,
        "mode": mode,
        "displayPrice": product.displayPrice,
      ]
    }
    return out
  }

  /// 会员判定的三值答复：active / none / unknown。
  ///
  /// none 只在「以前有过交易、但现在没有有效订阅」时给，
  /// 空列表且从无交易记录一律算 unknown（本次没答复），避免把新机误判成未付费。
  static func entitlementState() async -> [String: Any] {
    var ids: [String] = []
    var expiresAt = 0
    var environment = ""
    for await item in Transaction.currentEntitlements {
      guard case .verified(let tx) = item else { continue }
      guard tx.productType == .autoRenewable else { continue }
      if tx.revocationDate != nil { continue }
      ids.append(tx.productID)
      if let exp = tx.expirationDate {
        let ms = Int(exp.timeIntervalSince1970 * 1000)
        if ms > expiresAt { expiresAt = ms }
      }
      if #available(iOS 16.0, *) {
        environment = tx.environment == .sandbox ? "sandbox" : "production"
      }
    }
    var out: [String: Any] = [
      "ids": ids,
      "expiresAt": expiresAt,
      "environment": environment,
    ]
    if !ids.isEmpty {
      out["state"] = "active"
      return out
    }
    var hadHistory = false
    for await item in Transaction.all {
      guard case .verified(let tx) = item else { continue }
      if tx.productType == .autoRenewable {
        hadHistory = true
        break
      }
    }
    out["state"] = hadHistory ? "none" : "unknown"
    return out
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

    // 设备钥匙：存钥匙串 / 读 / 删（不再用 App Attest）
    if let keyRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "VoiceBrainDeviceKey"
    ) {
      DeviceKeyBridge.register(with: keyRegistrar.messenger())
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
/// 设备钥匙存取：只负责把服务器发的设备钥匙存进钥匙串 / 读出来 / 删掉。
/// 不再使用 App Attest。
final class DeviceKeyBridge {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "voicebrain/device_key",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "read":
        result(DeviceKeyBridge.read())
      case "write":
        let args = call.arguments as? [String: Any] ?? [:]
        guard let key = args["key"] as? String, !key.isEmpty else {
          result(
            FlutterError(
              code: "bad_args",
              message: "write expects key",
              details: nil
            )
          )
          return
        }
        let status = DeviceKeyBridge.write(key)
        if status == errSecSuccess {
          result(true)
        } else {
          result(
            FlutterError(
              code: "keychain_write_failed",
              message: "SecItemAdd status \(status)",
              details: ["status": status]
            )
          )
        }
      case "clear":
        DeviceKeyBridge.delete()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - 钥匙串

  private static let service = "com.lennywang1331.voicebrain.device_key"
  private static let account = "device_key"

  private static func base() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  private static func read() -> String? {
    var query = base()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
          let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private static func write(_ value: String) -> OSStatus {
    SecItemDelete(base() as CFDictionary)
    var add = base()
    add[kSecValueData as String] = Data(value.utf8)
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    return SecItemAdd(add as CFDictionary, nil)
  }

  private static func delete() {
    SecItemDelete(base() as CFDictionary)
  }
}