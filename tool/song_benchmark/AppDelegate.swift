import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "strnadi/benchmark",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "device":
        var info = utsname()
        uname(&info)
        let identifier = withUnsafeBytes(of: &info.machine) {
          String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        result([
          "model": identifier,
          "ios": UIDevice.current.systemVersion,
          "ram": NSNumber(value: ProcessInfo.processInfo.physicalMemory),
        ])
      case "keepScreenOn":
        UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
