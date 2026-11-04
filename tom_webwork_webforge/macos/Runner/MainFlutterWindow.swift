import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    WebworkClipboard.register(
      messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  // D4 §4.5: closing the window is quitting the app (it has one window), so
  // the close is routed through `NSApp.terminate`, which FlutterAppDelegate
  // hands to the framework as an exit request the shell can refuse. Closing
  // the window directly would tear the view down first and ask afterwards,
  // leaving no window to show the unsaved-changes prompt in.
  override func performClose(_ sender: Any?) {
    NSApp.terminate(sender)
  }
}

/// The macOS half of `tom_webwork_app/clipboard` (D3 §6).
///
/// Answers only the protected-copy methods; the rich copy (D5 §7) is placed by
/// `osascript` on this platform and never comes here, so anything else is
/// `FlutterMethodNotImplemented` — which the Dart side reads as "no runner".
enum WebworkClipboard {
  /// nspasteboard.org markers: clipboard managers do not record an item that
  /// carries them.
  static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
  static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

  static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "tom_webwork_app/clipboard", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      let board = NSPasteboard.general
      switch call.method {
      case "placeConcealed":
        guard let text = args?["text"] as? String else {
          result(FlutterError(code: "bad-args", message: "text", details: nil))
          return
        }
        board.clearContents()
        board.declareTypes([.string, concealed, transient], owner: nil)
        board.setString(text, forType: .string)
        board.setData(Data(), forType: concealed)
        board.setData(Data(), forType: transient)
        result(board.changeCount)
      case "clearIfUnchanged":
        guard let count = args?["changeCount"] as? Int else {
          result(FlutterError(code: "bad-args", message: "changeCount", details: nil))
          return
        }
        if board.changeCount == count {
          board.clearContents()
          result(true)
        } else {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    WebworkClipboard.channel = channel
  }
}
