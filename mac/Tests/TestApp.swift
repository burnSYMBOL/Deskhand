// A throwaway app for the live checks. It writes what happens to it to the file named by its first argument.
import AppKit
import WebKit
let log = FileHandle(forWritingAtPath: CommandLine.arguments[1])!
func say(_ s: String) { log.seekToEndOfFile(); log.write((s + "\n").data(using: .utf8)!) }
final class Text: NSTextView { override func scrollWheel(with e: NSEvent) { say("scroll \(e.scrollingDeltaY)"); super.scrollWheel(with: e) } }
final class D: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var windows: [NSWindow] = []; var web: WKWebView?
    func applicationDidFinishLaunching(_ n: Notification) {
        for i in 0..<2 {
            let w = NSWindow(contentRect: NSRect(x: 420 + i * 60, y: 380 - i * 40, width: 640, height: 380), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Check window \(i + 1)"; w.isReleasedWhenClosed = false
            let t = Text(frame: w.contentView!.bounds); t.autoresizingMask = [.width, .height]; t.font = .systemFont(ofSize: 30); t.string = "lanterns some words to select here\nhttps://example.com/page"; w.contentView = t
            w.makeKeyAndOrderFront(nil); windows.append(w)
        }
        let m = NSMenu(), i = NSMenuItem(), e = NSMenu(title: "Edit"); m.addItem(NSMenuItem()); m.item(at: 0)!.submenu = NSMenu(); i.submenu = e; m.addItem(i)
        for (t, a, k) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v")] { e.addItem(withTitle: t, action: a, keyEquivalent: k) }
        NSApp.mainMenu = m
        if !CommandLine.arguments.contains("web") { NSApp.activate(ignoringOtherApps: true) }; say("ready")
        if CommandLine.arguments.contains("web") {
            let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); let v = WKWebView(frame: .init(x: 0, y: 0, width: 300, height: 200), configuration: c); v.navigationDelegate = self; web = v
            windows[0].contentView!.addSubview(v); v.load(URLRequest(url: URL(string: "https://example.com/?\(getpid())")!, timeoutInterval: 5))
        }
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { say("web loaded") }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { say("web failed \((e as NSError).code)") }
    var asks = 0
    // Says no the first time, so that another quitting app on this Mac can't hide whether Deskhand asked too.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { asks += 1; say("asked to quit \(asks)"); return .terminateCancel }
}
signal(SIGTERM) { _ in exit(0) }
let d = D(); NSApplication.shared.delegate = d; NSApp.setActivationPolicy(.regular); NSApp.run()
