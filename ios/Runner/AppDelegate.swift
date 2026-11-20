import Flutter
import UIKit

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
  }
}
