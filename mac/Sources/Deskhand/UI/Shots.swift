import SwiftUI

/// Pictures of every page, for checking the design without touching the real app.
enum Shots {
    static var on = false
    static func run(to dir: String) -> Never {
        on = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let s = Store.shared
        func app(_ p: String) -> AppRef { AppRef(url: URL(fileURLWithPath: p)) }
        s.p.quitNever = QuitOnClose.unityApps() + [app("/System/Applications/Music.app")]
        s.p.blocked = ["/System/Applications/Chess.app", "/System/Applications/Stocks.app", "/System/Applications/News.app"].map(app)
        Live.shared.trusted = true
        let names = ["/System/Applications/Mail.app", "/System/Applications/Music.app", "/System/Applications/Messages.app", "/System/Applications/Maps.app", "/System/Applications/App Store.app", "/System/Applications/Photos.app", "/Applications/Safari.app", "/System/Applications/Podcasts.app"]
        Traffic.shared.fake(names.enumerated().map { i, n in Traffic.App(ref: app(n), down: [1200, 640_000, 90, 0, 2_400_000, 30_000, 210_000, 0][i], up: [800, 9000, 300, 0, 40_000, 900_000, 12_000, 0][i], total: Double(1000 - i)) })
        func shoot<V: View>(_ v: V, _ name: String, _ size: CGSize, dark: Bool) {
            let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.isReleasedWhenClosed = false
            let h = NSHostingView(rootView: v.frame(width: size.width, height: size.height)); w.contentView = h
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
            h.cacheDisplay(in: h.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            w.orderOut(nil)
        }
        NSApp.setActivationPolicy(.accessory)
        let size = CGSize(width: 1000, height: 720)
        shoot(RootView(), "0-welcome", size, dark: false)
        s.p.welcomed = true
        for (i, p) in Page.allCases.enumerated() { Nav.shared.page = p; shoot(RootView(), "\(i + 1)-\(p.rawValue)", size, dark: i % 2 == 1) }
        Nav.shared.page = .internet; shoot(RootView(), "internet-light", size, dark: false)
        shoot(ButtonEditor(b: BarButton(kind: .url, name: "YouTube", symbol: "play.rectangle", value: "https://www.youtube.com/results?search_query={text}", custom: true)), "editor", CGSize(width: 460, height: 380), dark: false)
        exit(0)
    }
}
