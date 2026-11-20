// Loads a harness HTML in a visible WKWebView (as the probe's macOS app shows
// the page) and prints what the page posts to `done`. Throwaway (mdprobe3).
import Cocoa
import WebKit
class D: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
  var win: NSWindow!; var web: WKWebView!
  func applicationDidFinishLaunching(_ n: Notification) {
    let c = WKWebViewConfiguration()
    c.userContentController.add(self, name: "done")
    web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: c)
    if #available(macOS 13.3, *) { web.isInspectable = true }
    win = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1200, height: 900), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    win.contentView = web; win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    let html = try! String(contentsOfFile: CommandLine.arguments[1])
    web.loadHTMLString(html, baseURL: URL(string: "https://probe.invalid/"))
    DispatchQueue.main.asyncAfter(deadline: .now() + 180) { print("TIMEOUT"); exit(2) }
  }
  func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
    print("RESULT \(m.body)"); fflush(stdout); exit(0)
  }
}
let app = NSApplication.shared; let d = D(); app.delegate = d; app.setActivationPolicy(.regular); app.run()
