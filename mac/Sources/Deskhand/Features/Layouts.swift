import AppKit

/// Where windows were, under a name of the user's own.
struct Layout: Codable, Equatable, Identifiable {
    struct Place: Codable, Equatable {
        var app: AppRef
        var title = "" // only kept when the app has several windows, to tell them apart
        var part: CGRect // in fractions of the screen beside the Dock and the menu bar, so it still fits after those change
        var screen = ""
    }
    var id = UUID().uuidString, name: String, places: [Place]
    var key: String { Self.prefix + id }
    static let prefix = "layout."

    static func part(of f: CGRect, in u: CGRect) -> CGRect { CGRect(x: (f.minX - u.minX) / u.width, y: (f.minY - u.minY) / u.height, width: f.width / u.width, height: f.height / u.height) }
    static func frame(_ p: CGRect, in u: CGRect) -> CGRect {
        let w = min(max(p.width, 0.02), 1) * u.width, h = min(max(p.height, 0.02), 1) * u.height
        // A bit may hang off the screen, as it did when it was saved, but never so much that the window can't be reached.
        let x = min(max(u.minX + p.minX * u.width, u.minX - w * 0.8), u.maxX - w * 0.2), y = min(max(u.minY + p.minY * u.height, u.minY), u.maxY - 30)
        return CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
    }
    /// Which window goes to which place: first the ones with the same title, then the rest from front to back.
    static func match(_ wanted: [String], _ have: [String]) -> [Int?] {
        var free = Array(have.indices), r = [Int?](repeating: nil, count: wanted.count)
        for (i, t) in wanted.enumerated() where !t.isEmpty { if let j = free.firstIndex(where: { have[$0] == t }) { r[i] = free.remove(at: j) } }
        for i in wanted.indices where r[i] == nil && !free.isEmpty { r[i] = free.removeFirst() }
        return r
    }
    static func freeName(_ all: [Layout]) -> String { (1...).lazy.map { "Layout \($0)" }.first { n in !all.contains { $0.name == n } }! }
}

/// Saves where windows are and puts them back. Does nothing at all in between.
final class Layouts {
    static let shared = Layouts()
    private let queue = DispatchQueue(label: "layouts", qos: .userInitiated)
    private(set) var note: String? // what went wrong last time, shown on the page

    private static func name(_ s: NSScreen) -> String {
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID, let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, u) as String
    }
    /// The windows of this desktop, front to back, without Deskhand's own and those of apps that are left alone.
    func look(only: pid_t? = nil) -> [Layout.Place] {
        var apps: [pid_t: [AX]] = [:], refs: [pid_t: AppRef] = [:], all: [(pid: pid_t, place: Layout.Place)] = []
        for w in ScreenWindow.list() where w.layer == 0 && w.alpha > 0.05 && (only == nil || w.pid == only) {
            if apps[w.pid] == nil {
                apps[w.pid] = []
                guard let a = NSRunningApplication(processIdentifier: w.pid), a.activationPolicy == .regular, a.bundleIdentifier != Bundle.main.bundleIdentifier || only != nil, !Snapper.skips(w.pid), let ref = AppRef(running: a) else { continue }
                refs[w.pid] = ref; apps[w.pid] = AX(pid: w.pid).windows
            }
            guard let ref = refs[w.pid], let x = apps[w.pid]?.first(where: { $0.windowID == w.id }), x.subrole == "AXStandardWindow", !x.isFullScreen, let f = x.frame, let s = NSScreen.holding(f) else { continue }
            all.append((w.pid, .init(app: ref, title: x.title, part: Layout.part(of: f, in: s.usable), screen: Self.name(s))))
        }
        return all.map { one in var p = one.place; if all.filter({ $0.place.app.id == p.app.id }).count < 2 { p.title = "" }; return p }
    }

    /// Saves the windows as they are now, as a new layout or in place of an old one.
    func save(over id: String? = nil, done: @escaping () -> Void = {}) {
        queue.async { [self] in
            let places = AX.trusted ? look() : []
            DispatchQueue.main.async { [self] in
                if places.isEmpty { tell(AX.trusted ? "No windows to save on this desktop." : "Deskhand needs Accessibility permission to see where windows are."); done(); return }
                tell(nil)
                if let id { if let i = Store.shared.p.layouts.firstIndex(where: { $0.id == id }) { Store.shared.p.layouts[i].places = places } }
                else { Store.shared.p.layouts.append(Layout(name: Layout.freeName(Store.shared.p.layouts), places: places)) }
                done()
            }
        }
    }
    private func tell(_ t: String?) { if note != t { note = t; Side.shared.tell() } }

    func put(_ id: String) { if let l = Store.shared.p.layouts.first(where: { $0.id == id }) { put(l.places) } }
    func put(_ places: [Layout.Place], done: @escaping () -> Void = {}) {
        let open = Store.shared.p.layoutsOpen
        queue.async { [self] in
            guard AX.trusted else { DispatchQueue.main.async { self.tell("Deskhand needs Accessibility permission to move windows."); done() }; return }
            var left: [(app: AppRef, places: [Layout.Place], fresh: Bool)] = [], placed: [(Layout.Place, AX)] = [], order: [String] = []
            for p in places where !order.contains(p.app.id) { order.append(p.app.id); left.append((p.app, places.filter { $0.app.id == p.app.id }, false)) }
            left = left.filter { g in let n = arrange(g.app, g.places, &placed); return n == 0 }
            if open, !left.isEmpty {
                for i in left.indices { left[i].fresh = start(left[i].app) }
                // Only while the apps that were just opened get ready, and never longer than this.
                let end = Date().addingTimeInterval(20); var settling: [(app: AppRef, places: [Layout.Place], until: Date)] = []
                while Date() < end, !left.isEmpty || !settling.isEmpty {
                    Thread.sleep(forTimeInterval: 0.25)
                    left = left.filter { g in
                        guard arrange(g.app, g.places, &placed) > 0 else { return true }
                        settling.append((g.app, g.places, Date().addingTimeInterval(1.5))); return false
                    }
                    // Apps often put their windows where they were themselves, or open a second one, a moment after the first shows.
                    settling = settling.filter { g in if Date() < g.until { return true }; placed.removeAll { $0.0.app.id == g.app.id }; _ = arrange(g.app, g.places, &placed); return false }
                }
            }
            // From back to front, so that what was on top is on top again.
            for p in places.reversed() { placed.first { $0.0 == p }?.1.el.raise() }
            if let top = places.first(where: { p in placed.contains { $0.0 == p } }), let a = Self.running(top.app) { a.activate() }
            let missing = left.map(\.app.name)
            DispatchQueue.main.async { SeamDrag.shared.changed(); self.tell(missing.isEmpty || !open ? nil : "No window to place for \(missing.formatted(.list(type: .and))).") ; done() }
        }
    }
    private static func running(_ r: AppRef) -> NSRunningApplication? { NSWorkspace.shared.runningApplications.first { !$0.isTerminated && $0.activationPolicy == .regular && r.matches(id: $0.bundleIdentifier, path: $0.bundleURL?.path) } }
    /// Opens the app without bringing it forward. One that is running without a window makes one, as after a click in the Dock.
    private func start(_ r: AppRef) -> Bool {
        guard let u = r.isInstalled ? URL(fileURLWithPath: r.path) : r.bundleID.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: r.bundleID) else { return false }
        let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: u, configuration: c); return true
    }
    /// Returns how many windows it placed.
    private func arrange(_ r: AppRef, _ places: [Layout.Place], _ placed: inout [(Layout.Place, AX)]) -> Int {
        guard let a = Self.running(r), a.isFinishedLaunching else { return 0 }
        if a.isHidden { a.unhide() }
        let all = AX(pid: a.processIdentifier).windows.filter { $0.subrole == "AXStandardWindow" || $0.bool("AXMinimized") == true }.filter { !$0.isFullScreen }
        var n = 0
        for (p, j) in zip(places, Layout.match(places.map(\.title), all.map(\.title))) {
            guard let j, let s = NSScreen.screens.first(where: { Self.name($0) == p.screen }) ?? NSScreen.screens.first else { continue }
            let w = all[j]
            if w.bool("AXMinimized") == true { w.set("AXMinimized", kCFBooleanFalse); for _ in 0..<12 where w.bool("AXMinimized") == true { Thread.sleep(forTimeInterval: 0.05) } }
            Snapper.shared.queue.sync { Snapper.shared.fit(w, Layout.frame(p.part, in: s.usable)) }
            placed.append((p, w)); n += 1
        }
        return n
    }
    func fill(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ id: String?) { let i = NSMenuItem(title: t, action: #selector(pick(_:)), keyEquivalent: ""); i.target = self; i.representedObject = id; m.addItem(i) }
        for l in Store.shared.p.layouts { add(l.name, l.id) }
        if !Store.shared.p.layouts.isEmpty { m.addItem(.separator()) }
        add("Save the windows as they are now", nil)
    }
    /// After saving, the page opens to give it a name.
    @objc private func pick(_ i: NSMenuItem) { if let id = i.representedObject as? String { put(id) } else { save { AppDelegate.shared.showWindow(.windows) } } }
}
