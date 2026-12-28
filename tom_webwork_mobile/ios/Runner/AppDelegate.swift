import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// The *Open in* menu on show; kept while it is, it closes otherwise.
  private var openIn: UIDocumentInteractionController?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WebworkAnotherApp")!
    let channel = FlutterMethodChannel(
      name: "tom_webwork_mobile/another_app",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  /// Open in another app (OR-12): a file of the app goes to another app
  /// through the *Open in* menu; a changed copy comes back through the
  /// document picker (*Take back a changed copy*). A link opens in the
  /// platform's handler.
  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "openFile":
      guard let path = arguments["path"] as? String,
        let view = Self.topViewController()?.view
      else {
        result(FlutterError(code: "notShared", message: "no file or no view", details: nil))
        return
      }
      let controller = UIDocumentInteractionController(url: URL(fileURLWithPath: path))
      controller.name = arguments["title"] as? String
      openIn = controller
      let anchor = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
      if controller.presentOpenInMenu(from: anchor, in: view, animated: true) {
        result(nil)
      } else {
        openIn = nil
        result(FlutterError(code: "noApp", message: "no app on this device opens the file", details: nil))
      }
    case "openUri":
      guard let text = arguments["uri"] as? String, let url = URL(string: text) else {
        result(FlutterError(code: "notShared", message: "no link", details: nil))
        return
      }
      UIApplication.shared.open(url) { opened in
        opened
          ? result(nil)
          : result(FlutterError(code: "noApp", message: "no app opens \(text)", details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The view controller on top of the key window, to show the menu over.
  private static func topViewController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    var top = window?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
