import AppKit
import SwiftUI

/// The line between windows that sit side by side (or one above the other). Everything on the line moves together.
struct Seam {
    struct Win: Equatable { let id: CGWindowID, pid: pid_t; var frame: CGRect }
    /// True for a line that runs up and down, between a left and a right window.
    let upright: Bool
    let first: [Win], second: [Win] // left or top, right or bottom
    /// Where the line is and how far it runs, along with the space between the windows.
    let strip: CGRect

    /// `windows` come front to back. `covers` marks things like the Dock that hide a window but can't be resized.
    static func find(at p: CGPoint, in windows: [(win: Win, covers: Bool)], gap: CGFloat) -> Seam? {
        look(p, windows, gap, upright: true) ?? look(p, windows, gap, upright: false)
    }

    /// Whether there is any line at all that a cursor could find.
    static func any(in list: [(win: Win, covers: Bool)], gap: CGFloat) -> Bool {
        for (i, a) in list.enumerated() where !a.covers {
            for (j, b) in list.enumerated() where i != j && !b.covers {
                for upright in [true, false] {
                    let l = upright ? a.win.frame : turn(a.win.frame), r = upright ? b.win.frame : turn(b.win.frame)
                    guard (-2...(gap + 6)).contains(r.minX - l.maxX), abs(l.minY - r.minY) <= 4 || abs(l.maxY - r.maxY) <= 4 else { continue }
                    let x = (l.maxX + r.minX) / 2, low = max(l.minY, r.minY) + 15, high = min(l.maxY, r.maxY) - 15
                    guard high > low else { continue }
                    // Part of the line may lie under another window.
                    for y in Array(stride(from: low, to: high, by: 24)) + [high] where look(upright ? CGPoint(x: x, y: y) : CGPoint(x: y, y: x), list, gap, upright: upright) != nil { return true }
                }
            }
        }
        return false
    }

    private static func turn(_ r: CGRect) -> CGRect { CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) }

    private static func look(_ p0: CGPoint, _ list: [(win: Win, covers: Bool)], _ gap: CGFloat, upright: Bool) -> Seam? {
        // For a line that runs sideways, swap x and y and look for the same thing.
        let p = upright ? p0 : CGPoint(x: p0.y, y: p0.x)
        let f = list.map { upright ? $0.win.frame : turn($0.win.frame) }
        let slack: CGFloat = 4, widest = gap + 6
        /// Whether this spot of window i can be seen.
        func shows(_ i: Int, _ q: CGPoint) -> Bool { !f[..<i].contains { $0.contains(q) } }
        func along(_ r: CGRect) -> Bool { p.y > r.minY + 14 && p.y < r.maxY - 14 } // the corners stay with the window
        guard let a = f.indices.first(where: { !list[$0].covers && along(f[$0]) && p.x >= f[$0].maxX - slack && p.x <= f[$0].maxX + widest + slack && shows($0, CGPoint(x: f[$0].maxX - 8, y: p.y)) }),
              let b = f.indices.first(where: { $0 != a && !list[$0].covers && along(f[$0]) && p.x <= f[$0].minX + slack && p.x >= f[$0].minX - widest - slack && shows($0, CGPoint(x: f[$0].minX + 8, y: p.y)) })
        else { return nil }
        let l = f[a], r = f[b]
        guard (-2...widest).contains(r.minX - l.maxX), abs(l.minY - r.minY) <= 4 || abs(l.maxY - r.maxY) <= 4 else { return nil }
        // Something else lying over the line has the click.
        if f[..<max(a, b)].enumerated().contains(where: { $0.offset != a && $0.offset != b && $0.element.contains(p) }) { return nil }
        let top = min(l.minY, r.minY) - 4, bottom = max(l.maxY, r.maxY) + 4
        func fits(_ i: Int) -> Bool { !list[i].covers && f[i].minY >= top && f[i].maxY <= bottom }
        let left = f.indices.filter { fits($0) && abs(f[$0].maxX - l.maxX) <= 3 && shows($0, CGPoint(x: f[$0].maxX - 8, y: f[$0].midY)) || $0 == a }
        let right = f.indices.filter { fits($0) && abs(f[$0].minX - r.minX) <= 3 && shows($0, CGPoint(x: f[$0].minX + 8, y: f[$0].midY)) || $0 == b }
        let s = CGRect(x: l.maxX, y: max(l.minY, r.minY), width: max(0, r.minX - l.maxX), height: min(l.maxY, r.maxY) - max(l.minY, r.minY))
        return Seam(upright: upright, first: left.map { list[$0].win }, second: right.map { list[$0].win }, strip: upright ? s : turn(s))
    }

    /// Keeps the move from making any window smaller than it can be.
    static func limit(_ d: CGFloat, first: [(size: CGFloat, least: CGFloat)], second: [(size: CGFloat, least: CGFloat)]) -> CGFloat {
        let low = first.map { min(0, $0.least - $0.size) }.max() ?? 0, high = second.map { max(0, $0.size - $0.least) }.min() ?? 0
        return min(max(d, low), high)
    }
    /// Where a window goes when the line moves by d.
    func moved(_ r: CGRect, isFirst: Bool, by d: CGFloat) -> CGRect {
        var r = r
        switch (upright, isFirst) {
        case (true, true): r.size.width += d
        case (true, false): r.origin.x += d; r.size.width -= d
        case (false, true): r.size.height += d
        case (false, false): r.origin.y += d; r.size.height -= d
        }
        return r
    }
}

/// Drags the line between windows. Mouse events come in on the input thread; windows are moved on the snapping queue.
final class SeamDrag {
    static let shared = SeamDrag()
    private struct Part { let win: Seam.Win, ax: AX, first: Bool; var least: CGFloat; var now: CGRect }
    private let lock = NSLock()
    private var seam: Seam?, start: CGFloat = 0, goal: CGFloat = 0, done: CGFloat = 0, busy = false, ended = false
    private var parts: [Part] = [], fancy: [AX] = []
    private let watch = DispatchQueue(label: "seam", qos: .userInitiated)
    private var looked = 0.0, hovering = false
    private var known: [(win: Seam.Win, covers: Bool)] = [], taken = -100.0 // the windows as they were a moment ago, only used on `watch`
    private var change = 0.0 // when something last happened that may have moved a window
    private(set) var lists = 0

    static func windows() -> [(win: Seam.Win, covers: Bool)] {
        let me = ProcessInfo.processInfo.processIdentifier, screens = NSScreen.screens.map(\.frame.size)
        var left: [pid_t: Bool] = [:] // asked once for each app
        func skips(_ p: pid_t) -> Bool { if let k = left[p] { return k }; let k = Snapper.skips(p); left[p] = k; return k }
        return ScreenWindow.list().compactMap { w in
            guard w.alpha > 0.05 else { return nil }
            if w.layer != 0, w.pid == me || screens.contains(where: { w.frame.width >= $0.width * 0.95 && w.frame.height >= $0.height * 0.9 }) { return nil }
            return (Seam.Win(id: w.id, pid: w.pid, frame: w.frame), w.layer != 0 || skips(w.pid))
        }
    }
    private static var on: Bool { let p = Store.shared.now; return p.snapOn && p.seamOn && !MissionControl.shared.showing }

    // MARK: Mouse events. True keeps the event from the app.

    /// Hold a key (Option, unless changed) to size just the one window.
    func down(_ p: CGPoint, alone: Bool) -> Bool {
        guard Self.on, !alone, let s = Seam.find(at: p, in: Self.windows(), gap: Store.shared.now.gap) else { return false }
        lock.lock(); defer { lock.unlock() }
        guard seam == nil else { return true } // the last drag is still being finished
        seam = s; start = s.upright ? p.x : p.y; goal = 0; done = 0; ended = false; busy = true
        Snapper.shared.queue.async { self.begin(s); self.work() }
        DispatchQueue.main.async { SeamLine.shared.show(s, by: 0) }
        return true
    }
    func dragged(_ p: CGPoint) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let s = seam, !ended else { return false }
        goal = (s.upright ? p.x : p.y) - start
        if !busy { busy = true; Snapper.shared.queue.async { self.work() } }
        return true
    }
    func up() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard seam != nil, !ended else { return false }
        ended = true
        if !busy { busy = true; Snapper.shared.queue.async { self.work() } }
        return true
    }
    /// Shows the line when the cursor rests on it.
    func moved(_ p: CGPoint) {
        let t = ProcessInfo.processInfo.systemUptime
        guard t - looked > (hovering ? 0.05 : 0.15), Self.on else { return }
        looked = t
        watch.async { [self] in
            lock.lock(); let c = change; lock.unlock()
            let gap = Store.shared.now.gap
            // Asking for every window is slow, so remember them until something happens. Windows also change by themselves, so not for too long.
            if taken < c + 0.6 || t - taken > 4 { list(t) }
            var s = Seam.find(at: p, in: known, gap: gap)
            if s != nil, t - taken > 0.4 { list(t); s = Seam.find(at: p, in: known, gap: gap) } // be sure before showing it
            lock.lock(); let dragging = seam != nil; hovering = s != nil; lock.unlock()
            if !dragging { DispatchQueue.main.async { if let s { SeamLine.shared.show(s, by: 0) } else { SeamLine.shared.hide() } } }
        }
    }
    private func list(_ t: Double) { known = Self.windows(); taken = t; lists += 1 }
    /// Windows may have moved: a click, another app in front, another desktop.
    /// Once things have settled it looks whether any windows are side by side. Only then does the cursor matter.
    func changed() {
        lock.lock(); change = ProcessInfo.processInfo.systemUptime; let first = !asked; asked = true; lock.unlock()
        if first { watch.asyncAfter(deadline: .now() + 0.7) { self.settle() } }
    }
    private var asked = false, again = false // `again` only on `watch`
    private func settle() {
        let t = ProcessInfo.processInfo.systemUptime
        lock.lock(); let since = t - change; if since >= 0.65 { asked = false }; lock.unlock()
        if since < 0.65 { watch.asyncAfter(deadline: .now() + 0.7 - since) { self.settle() }; return } // still busy
        check(t)
        guard !again else { return }
        again = true; watch.asyncAfter(deadline: .now() + 1.6) { self.again = false; self.check(ProcessInfo.processInfo.systemUptime) } // some windows take their time
    }
    private func check(_ t: Double) {
        let p = Store.shared.now
        guard p.snapOn, p.seamOn, AX.trusted else { Taps.shared.follow(.neighbors, false); return }
        list(t)
        let any = Seam.any(in: known, gap: p.gap); Taps.shared.follow(.neighbors, any)
        if !any { lock.lock(); let was = hovering, dragging = seam != nil; hovering = false; lock.unlock(); if was, !dragging { DispatchQueue.main.async { SeamLine.shared.hide() } } }
    }
    func stop() { DispatchQueue.main.async { SeamLine.shared.hide() } }

    // MARK: On the snapping queue

    private func begin(_ s: Seam) {
        parts = []; fancy = []
        for (list, first) in [(s.first, true), (s.second, false)] {
            for w in list {
                let all = AX(pid: w.pid).windows
                guard let ax = all.first(where: { $0.windowID == w.id }) else { continue }
                let size = s.upright ? w.frame.width : w.frame.height
                parts.append(Part(win: w, ax: ax, first: first, least: ax.canSet("AXSize") ? min(size, 120) : size, now: w.frame))
            }
        }
        for pid in Set(parts.map(\.win.pid)) { // apps with this flag animate every size and lag behind
            let a = AX(pid: pid)
            if a.bool("AXEnhancedUserInterface") == true { a.set("AXEnhancedUserInterface", kCFBooleanFalse); fancy.append(a) }
        }
    }

    private func work() {
        while true {
            lock.lock()
            guard let s = seam else { busy = false; lock.unlock(); return }
            let want = goal, over = ended
            lock.unlock()
            let d = apply(s, want)
            lock.lock()
            if goal == want, ended == over || over {
                busy = false
                if over { seam = nil }
                lock.unlock()
                if over { finish() }
                return
            }
            lock.unlock()
            _ = d
        }
    }

    private func bound(_ s: Seam, _ d: CGFloat) -> CGFloat {
        func sizes(_ first: Bool) -> [(size: CGFloat, least: CGFloat)] { parts.filter { $0.first == first }.map { (s.upright ? $0.win.frame.width : $0.win.frame.height, $0.least) } }
        return Seam.limit(d, first: sizes(true), second: sizes(false))
    }

    @discardableResult private func apply(_ s: Seam, _ want: CGFloat) -> CGFloat {
        guard parts.contains(where: \.first), parts.contains(where: { !$0.first }) else { return 0 }
        var d = bound(s, want).rounded()
        guard d != done else { return d }
        // The side that gets smaller goes first, so nothing overlaps. If a window refuses to get that small, the line stops there.
        let firstShrinks = d < done
        for i in parts.indices where parts[i].first == firstShrinks {
            set(i, s, d)
            guard let got = parts[i].ax.frame else { continue }
            let size = s.upright ? got.width : got.height, goal = s.moved(parts[i].win.frame, isFirst: parts[i].first, by: d), asked = s.upright ? goal.width : goal.height
            if size > asked + 2 { parts[i].least = size; d = bound(s, d).rounded() }
        }
        for i in parts.indices { set(i, s, d) }
        done = d
        DispatchQueue.main.async { SeamLine.shared.show(s, by: d) }
        return d
    }
    private func set(_ i: Int, _ s: Seam, _ d: CGFloat) {
        let to = s.moved(parts[i].win.frame, isFirst: parts[i].first, by: d), was = parts[i].now
        guard to != was else { return }
        if to.size.width * to.size.height < was.size.width * was.size.height { parts[i].ax.resize(to: to.size); if to.origin != was.origin { parts[i].ax.move(to: to.origin) } }
        else { if to.origin != was.origin { parts[i].ax.move(to: to.origin) }; parts[i].ax.resize(to: to.size) }
        parts[i].now = to
    }
    private func finish() {
        for p in parts { if let f = p.ax.frame { Snapper.shared.sized(p.win.id, f) } }
        fancy.forEach { $0.set("AXEnhancedUserInterface", kCFBooleanTrue) }
        parts = []; fancy = []
        DispatchQueue.main.async { SeamLine.shared.hide() }
    }
}

/// The grip that shows the line can be dragged.
final class SeamLine {
    static let shared = SeamLine()
    private var panel: NSPanel?, shown = false

    func show(_ s: Seam, by d: CGFloat) {
        let p = panel ?? {
            let p = NSPanel.overlay(level: .floating); p.ignoresMouseEvents = true
            p.contentView = NSHostingView(rootView: SeamLineView()); return p
        }()
        panel = p
        let c = CGPoint(x: s.strip.midX + (s.upright ? d : 0), y: s.strip.midY + (s.upright ? 0 : d)), long = min(72, (s.upright ? s.strip.height : s.strip.width) * 0.5)
        let r = s.upright ? CGRect(x: c.x - 4, y: c.y - long / 2, width: 8, height: long) : CGRect(x: c.x - long / 2, y: c.y - 4, width: long, height: 8)
        p.setFrame(NSScreen.flip(r), display: true)
        if !shown { shown = true; p.alphaValue = 0; p.orderFrontRegardless(); NSAnimationContext.runAnimationGroup { $0.duration = 0.12; p.animator().alphaValue = 1 } }
    }
    func hide() {
        guard shown, let p = panel else { return }
        shown = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; p.animator().alphaValue = 0 }) { [weak self] in if self?.shown == false { p.orderOut(nil) } }
    }
}
struct SeamLineView: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    var body: some View { Capsule().fill(Color.brand).overlay(Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 1.5)) }
}
