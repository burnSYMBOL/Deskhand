import AppKit
import SwiftUI

/// Puts a close and a quit button on every window in Mission Control.
final class MissionControl {
    static let shared = MissionControl()
    struct Thumb: Equatable { var title: String; var frame: CGRect; var index: Int }
    enum Hit: Equatable { case close(Int), quit(Int) }

    private let lock = NSLock()
    private var _thumbs: [Thumb] = [], _showing = false, _hover: Hit?, _hoverThumb: Int?, swallowUp = false
    private var observer: AXObserver?, dockPID: pid_t = 0, timer: Timer?, last: [Thumb] = []
    private var buttons: [AX] = []
    private var gone: [(title: String, frame: CGRect)] = [] // main thread only
    private var overlays: [NSPanel] = []
    private var open: [(ax: AX, title: String, frame: CGRect, app: String)] = []
    private let queue = DispatchQueue(label: "mission", qos: .userInteractive)

    var showing: Bool { lock.lock(); defer { lock.unlock() }; return _showing }

    func update() {
        end()
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes); observer = nil }
        guard Store.shared.now.mcOn, AX.trusted, let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        dockPID = dock.processIdentifier
        var o: AXObserver?
        AXObserverCreate(dockPID, { _, _, name, _ in
            let n = name as String
            if n == "AXExposeShowAllWindows" || n == "AXExposeShowFrontWindows" { MissionControl.shared.begin() } else { MissionControl.shared.end() }
        }, &o)
        guard let o else { return }
        let el = AXUIElementCreateApplication(dockPID)
        for n in ["AXExposeShowAllWindows", "AXExposeShowFrontWindows", "AXExposeShowDesktop", "AXExposeExit"] { AXObserverAddNotification(o, el, n as CFString, nil) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        observer = o
    }
    /// The Dock restarts now and then, and the connection to it has to be made again.
    func checkDock() {
        let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier ?? 0
        if observer != nil, pid != 0, pid != dockPID { update() }
    }

    private func begin() {
        timer?.invalidate(); last = []; gone = []
        Taps.shared.follow(.mission, true)
        scan()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.refresh() }
    }
    private func end() {
        Taps.shared.follow(.mission, false); SeamDrag.shared.changed()
        timer?.invalidate(); timer = nil; last = []
        lock.lock(); _showing = false; _thumbs = []; _hover = nil; _hoverThumb = nil; lock.unlock()
        overlays.forEach { $0.orderOut(nil) }; overlays = []
    }

    /// Asks all apps at the same time: one that is slow to answer must not hold up a click.
    static func allWindows() -> [(ax: AX, title: String, frame: CGRect, app: String)] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }
        var found = [[(ax: AX, title: String, frame: CGRect, app: String)]](repeating: [], count: apps.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let l = AX(pid: apps[i].processIdentifier, timeout: 0.15).windows.compactMap { w in w.frame.map { (ax: w, title: w.title, frame: $0, app: apps[i].localizedName ?? "") } }
            lock.lock(); found[i] = l; lock.unlock()
        }
        return found.flatMap { $0 }
    }
    private var scanning = false // main thread only
    private func scan() {
        guard !scanning else { return }
        scanning = true
        queue.async { self.open = Self.allWindows(); DispatchQueue.main.async { self.scanning = false } }
    }

    private func refresh() {
        guard let mc = AX(pid: dockPID).children().first(where: { $0.string("AXIdentifier") == "mc" }) else { return }
        var found: [Thumb] = [], els: [AX] = []
        for display in mc.children() where display.string("AXIdentifier") == "mc.display" {
            for group in display.children() where group.string("AXIdentifier") == "mc.windows" {
                for b in group.children() {
                    guard let f = b.frame, f.width > 60, f.height > 40 else { continue }
                    let title = b.title
                    if gone.contains(where: { $0.title == title && $0.frame == f }) { continue }
                    found.append(Thumb(title: title, frame: f, index: found.count)); els.append(b)
                }
            }
        }
        // Wait until the windows have stopped flying around before drawing on them.
        let still = found == last
        last = found
        guard still else { return }
        buttons = els
        lock.lock()
        let new = _thumbs != found || !_showing
        _thumbs = found; _showing = true
        lock.unlock()
        if new { scan(); draw() }
    }

    static let size: CGFloat = 26
    static func closeRect(_ t: Thumb) -> CGRect { CGRect(x: t.frame.minX - 9, y: t.frame.minY - 9, width: size, height: size) }
    static func quitRect(_ t: Thumb) -> CGRect { closeRect(t).offsetBy(dx: size + 5, dy: 0) }

    private func hit(_ p: CGPoint) -> Hit? {
        let quit = Store.shared.now.mcShowQuit
        for t in _thumbs {
            if Self.closeRect(t).insetBy(dx: -3, dy: -3).contains(p) { return .close(t.index) }
            if quit, Self.quitRect(t).insetBy(dx: -2, dy: -3).contains(p) { return .quit(t.index) }
        }
        return nil
    }

    // These three run on the input thread.
    func moved(_ p: CGPoint) {
        lock.lock()
        guard _showing else { lock.unlock(); return }
        let h = hit(p), t = _thumbs.first { $0.frame.insetBy(dx: -10, dy: -10).contains(p) }?.index
        let new = h != _hover || t != _hoverThumb
        _hover = h; _hoverThumb = t
        lock.unlock()
        if new { DispatchQueue.main.async { self.overlays.forEach { $0.contentView?.needsDisplay = true } } }
    }
    func down(_ p: CGPoint, alt: Bool) -> Bool {
        lock.lock()
        guard _showing, let h = hit(p) else { lock.unlock(); return false }
        swallowUp = true
        let thumbs = _thumbs
        lock.unlock()
        DispatchQueue.main.async { self.act(h, thumbs, alt: alt) }
        return true
    }
    func up() -> Bool { lock.lock(); defer { swallowUp = false; lock.unlock() }; return swallowUp }

    private func act(_ h: Hit, _ thumbs: [Thumb], alt: Bool) {
        var i = 0, quit = false
        switch h { case .close(let n): i = n; quit = Store.shared.now.mcXQuits != alt; case .quit(let n): i = n; quit = true }
        guard thumbs.indices.contains(i), buttons.indices.contains(i) else { return }
        let t = thumbs[i], thumb = buttons[i]
        queue.async {
            let all = self.open.isEmpty ? Self.allWindows() : self.open
            let m = Self.match(t, all.map { ($0.title, $0.frame, $0.app) })
            // Two windows that look alike: choose the thumbnail itself, so the right one is certain to be in front.
            guard let first = m.first else { return }
            let samePID = Set(m.map { all[$0].ax.pid }).count == 1
            if quit, samePID {
                let pid = all[first].ax.pid
                self.quit(pid)
                self.watch(thumbs.compactMap { u in
                    let k = Self.match(u, all.map { ($0.title, $0.frame, $0.app) })
                    return k.isEmpty || k.contains { all[$0].ax.pid != pid } ? nil : (u, all[k[0]].ax)
                })
                return
            }
            if m.count == 1 { Self.close(all[first].ax); self.watch([(t, all[first].ax)]) } else {
                thumb.press()
                Thread.sleep(forTimeInterval: 0.6)
                guard let w = Snapper.focused(), m.contains(where: { all[$0].ax.windowID == w.windowID }) else { return }
                if quit { self.quit(w.pid) } else { Self.close(w) }
            }
        }
    }
    /// macOS keeps a closed window's empty place until Mission Control ends, so take the buttons off it here.
    /// A window that stays, for example to ask about saving, keeps them.
    private func watch(_ list: [(thumb: Thumb, ax: AX)], tries: Int = 15) {
        func look(_ left: Int) {
            queue.asyncAfter(deadline: .now() + 0.2) {
                let closed = list.indices.filter { i in !AX(pid: list[i].ax.pid, timeout: 0.3).windows.contains { CFEqual($0.el, list[i].ax.el) } }
                DispatchQueue.main.async {
                    guard self.timer != nil else { return }
                    for i in closed where !self.gone.contains(where: { $0.title == list[i].thumb.title && $0.frame == list[i].thumb.frame }) { self.gone.append((list[i].thumb.title, list[i].thumb.frame)) }
                }
                if closed.count < list.count, left > 1 { look(left - 1) }
            }
        }
        look(tries)
    }
    private func quit(_ pid: pid_t) {
        guard let a = NSRunningApplication(processIdentifier: pid) else { return }
        if a.bundleIdentifier == "com.apple.finder" { AX(pid: pid).windows.forEach(Self.close); return }
        a.terminate()
    }
    static func close(_ w: AX) { w.closeButton?.press() }

    /// Which windows a thumbnail could be: same title and same shape. More than one means it can't be told apart.
    static func match(_ t: Thumb, _ all: [(title: String, frame: CGRect, app: String)]) -> [Int] {
        func off(_ i: Int) -> CGFloat {
            let f = all[i].frame
            guard f.height > 0, t.frame.height > 0 else { return 9 }
            return abs(log((f.width / f.height) / (t.frame.width / t.frame.height)))
        }
        let named = all.indices.filter { all[$0].title == t.title && !t.title.isEmpty }
        if named.count == 1 { return named }
        // Windows without a title are listed under their app's name.
        let pool = named.isEmpty ? all.indices.filter { all[$0].app == t.title || all[$0].title.isEmpty && t.title.isEmpty } : named
        guard let best = pool.map(off).min(), best < 0.12 else { return [] }
        return pool.filter { off($0) <= best + 0.02 }.sorted { off($0) < off($1) }
    }

    private func draw() {
        let screens = NSScreen.screens
        if overlays.count != screens.count {
            overlays.forEach { $0.orderOut(nil) }
            overlays = screens.map { s in
                let p = NSPanel.overlay(level: .init(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow))))
                p.ignoresMouseEvents = true
                p.contentView = MissionOverlay(frame: CGRect(origin: .zero, size: s.frame.size))
                p.setFrame(s.frame, display: true)
                return p
            }
        }
        for p in overlays { p.contentView?.needsDisplay = true; if !p.isVisible { p.orderFrontRegardless() } }
    }
    func state() -> (thumbs: [Thumb], hover: Hit?, over: Int?) { lock.lock(); defer { lock.unlock() }; return (_thumbs, _hover, _hoverThumb) }
}

final class MissionOverlay: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        guard let w = window else { return }
        let s = MissionControl.shared.state(), o = NSScreen.flip(w.frame).origin, quit = Store.shared.now.mcShowQuit
        for t in s.thumbs {
            Self.badge(MissionControl.closeRect(t).offsetBy(dx: -o.x, dy: -o.y), "xmark", hot: s.hover == .close(t.index))
            if quit, s.over == t.index { Self.badge(MissionControl.quitRect(t).offsetBy(dx: -o.x, dy: -o.y), "power", hot: s.hover == .quit(t.index)) }
        }
    }
    static func badge(_ r: CGRect, _ symbol: String, hot: Bool) {
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.45); sh.shadowBlurRadius = 5; sh.shadowOffset = NSSize(width: 0, height: -1); sh.set()
        (hot ? NSColor(Color.stop) : NSColor(white: 0.13, alpha: 0.96)).setFill()
        NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let ring = NSBezierPath(ovalIn: r.insetBy(dx: 1.75, dy: 1.75)); ring.lineWidth = 1.5; ring.stroke()
        let c = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold).applying(.init(paletteColors: [.white]))
        if let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(c) {
            i.draw(in: CGRect(x: r.midX - i.size.width / 2, y: r.midY - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
