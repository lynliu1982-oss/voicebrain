import Flutter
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
      default:
        result(FlutterMethodNotImplemented)
      }
    }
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
  }
}
