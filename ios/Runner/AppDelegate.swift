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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "JNextCache") {
      FlutterMethodChannel(name: "io.github.jnext/actions", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          if call.method == "cacheBytes" { result(0); return }
          if call.method == "clearCache" { result(nil); return }
          guard call.method == "cacheDirectory" else {
            result(FlutterMethodNotImplemented)
            return
          }
          do {
            let root = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
              .appendingPathComponent("jnext-content", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            result(root.path)
          } catch {
            result(FlutterError(code: "cache_failed", message: "Cannot open cache", details: nil))
          }
        }
    }
  }
}
