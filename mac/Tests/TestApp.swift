// A throwaway app for the live checks. It writes what happens to it to the file named by its first argument.
import AppKit
import WebKit
let log = FileHandle(forWritingAtPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/dev/null")!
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
        // Never gives up: many downloads at once, each starting over the moment it ends.
        if CommandLine.arguments.contains("hammer") {
            let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 5; let s = URLSession(configuration: c)
            func go(_ u: String) { s.dataTask(with: URL(string: u + "?\(UInt32.random(in: 0...UInt32.max))")!) { d, _, _ in DispatchQueue.main.async { say(d.map { $0.count > 0 ? "got \($0.count)" : "nothing" } ?? "stopped"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { go(u) } } }.resume() }
            for u in ["https://example.com/", "https://www.apple.com/robots.txt", "https://www.cloudflare.com/robots.txt", "https://www.wikipedia.org/robots.txt"] { go(u) }
        }
        // One new connection every half second, by Apple's networking and through a helper program in turn.
        if CommandLine.arguments.contains("count") {
            func go(_ n: Int) {
                let u = ["https://example.com/", "https://www.wikipedia.org/robots.txt"][n / 2 % 2] + "?\(UInt32.random(in: 0...UInt32.max))", t = Process(), o = Pipe()
                func end(_ got: Int) { DispatchQueue.main.async { say(got > 0 ? "got \(n)" : "stopped \(n)"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { go(n + 1) } } }
                if n % 2 == 1 || CommandLine.arguments.contains("helpers") { /* exactly one connection each */ t.executableURL = URL(fileURLWithPath: "/usr/bin/curl"); t.arguments = ["-s", "-m", "3", u]; t.standardOutput = o; try? t.run(); DispatchQueue.global().async { end(o.fileHandleForReading.readDataToEndOfFile().count) } }
                else { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForResource = 2; URLSession(configuration: c).dataTask(with: URL(string: u)!) { d, _, _ in end(d?.count ?? 0) }.resume() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { go(0) }
        }
        // Quiet for a while, then one try: by name, by address and through a helper program in turn.
        if CommandLine.arguments.contains("quiet") {
            func go(_ n: Int) {
                let u = ["https://example.com/", "https://1.1.1.1/robots.txt", "https://www.apple.com/robots.txt"][n % 3] + "?\(UInt32.random(in: 0...UInt32.max))"
                func end(_ got: Int) { DispatchQueue.main.async { say(got > 0 ? "got \(got) try \(n)" : "stopped \(n)"); DispatchQueue.main.asyncAfter(deadline: .now() + 3) { go(n + 1) } } }
                if n % 4 == 3 {
                    let t = Process(), o = Pipe(); t.executableURL = URL(fileURLWithPath: "/usr/bin/curl"); t.arguments = ["-s", "-m", "3", u]; t.standardOutput = o; try? t.run()
                    DispatchQueue.global().async { end(o.fileHandleForReading.readDataToEndOfFile().count) }
                } else { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 2; c.timeoutIntervalForResource = 2; URLSession(configuration: c).dataTask(with: URL(string: u)!) { d, _, _ in end(d?.count ?? 0) }.resume() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { go(0) }
        }
        if CommandLine.arguments.contains("web") {
            let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); let v = WKWebView(frame: .init(x: 0, y: 0, width: 300, height: 200), configuration: c); v.navigationDelegate = self; web = v
            windows[0].contentView!.addSubview(v); v.load(URLRequest(url: URL(string: "https://example.com/?\(getpid())")!, timeoutInterval: 5))
        }
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { say("web loaded") }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { say("web failed \((e as NSError).code)"); if CommandLine.arguments.contains("hammer") { w.load(URLRequest(url: URL(string: "https://example.com/?\(UInt32.random(in: 0...UInt32.max))")!, timeoutInterval: 5)) } }
    var asks = 0
    // Says no the first time, so that another quitting app on this Mac can't hide whether Deskhand asked too.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { asks += 1; say("asked to quit \(asks)"); return .terminateCancel }
}
// With its own logging off, so that only the kernel can tell on it.
if CommandLine.arguments.contains("quiet"), getenv("OS_ACTIVITY_MODE") == nil { setenv("OS_ACTIVITY_MODE", "disable", 1); var a = CommandLine.arguments.map { strdup($0) } + [nil]; execv(Bundle.main.executablePath!, &a) }
signal(SIGTERM) { _ in exit(0) }
let d = D(); NSApplication.shared.delegate = d; NSApp.setActivationPolicy(.regular); NSApp.run()
