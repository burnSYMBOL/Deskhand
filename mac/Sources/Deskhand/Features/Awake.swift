import AppKit
import IOKit.pwr_mgt

/// Keeps the Mac awake for a while, or while certain apps are open. macOS does all the work: Deskhand only says so once and takes it back at the end.
final class Awake {
    static let shared = Awake()
    struct State: Codable, Equatable {
        var on = false, until: Date? // what the user turned on
        var apps: [String] = [] // the open apps that keep it awake too
        var any: Bool { on || !apps.isEmpty }
        /// Why, in words. "Until 14:30", "Until you turn it off" or "While Blender is open".
        var why: String {
            if on { return until.map { "Until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Until you turn it off" }
            return apps.isEmpty ? "" : "While \(apps.count > 3 ? "\(apps.count) apps" : apps.formatted(.list(type: .and))) \(apps.count == 1 ? "is" : "are") open"
        }
    }
    static let choices = [15, 30, 60, 120, 300, 480]
    static func label(_ minutes: Int) -> String {
        if minutes == 0 { return "Until I turn it off" }
        let (h, m) = (minutes / 60, minutes % 60)
        return [h > 0 ? "\(h) hour\(h == 1 ? "" : "s")" : nil, m > 0 ? "\(m) minute\(m == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: " ")
    }
    private(set) var now = State()
    private var id = IOPMAssertionID(0), end: DispatchSourceTimer?, excused = Set<String>() // apps that may let it sleep until they are opened again
    /// For checks: the apps that are open.
    var open: () -> [(id: String?, path: String?)] = { NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map { ($0.bundleIdentifier, $0.bundleURL?.path) } }

    /// 0 minutes is until it is turned off.
    func start(_ minutes: Int) { set(true, minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil, now.apps); remember() }
    /// Also lets it sleep while the apps that hold it now stay open.
    func stop() { excused.formUnion(holding().map(\.id)); set(false, nil, []); remember() }
    /// Whether the screen stays on too has changed.
    func again() { if now.any { hold() } }
    /// An app was opened or quit, or the list changed. macOS says so, nothing looks by itself.
    func apps() {
        if Store.shared.p.awakeApps.isEmpty, now.apps.isEmpty { return }
        let h = holding(); excused.formIntersection(h.map(\.id)); set(now.on, now.until, h.filter { !excused.contains($0.id) }.map(\.name))
    }
    private func holding() -> [AppRef] {
        let list = Store.shared.p.awakeApps; if list.isEmpty { return [] }
        let all = open(); return list.filter { r in all.contains { r.matches(id: $0.id, path: $0.path) } }
    }
    private func set(_ on: Bool, _ until: Date?, _ apps: [String]) {
        let next = State(on: on, until: until, apps: apps); guard next != now else { return }
        let held = now.any; now = next
        end?.cancel(); end = nil
        if let u = until {
            let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(wallDeadline: .now() + max(0, u.timeIntervalSinceNow), leeway: .seconds(1)); t.setEventHandler { [weak self] in if let s = self { s.set(false, nil, s.now.apps); s.remember() } }
            t.resume(); end = t
        }
        if now.any || held { hold() }
        Side.shared.tell(); AppDelegate.shared.updateMenu(); Cup.shared.update()
    }
    /// What the user turned on outlasts Deskhand: an update or a restart of the Mac must not end it unnoticed. Only turning it off or its end time does, and never an app that opens or quits.
    private func remember() {
        if now.on, let d = try? JSONEncoder().encode(State(on: true, until: now.until)) { Store.defaults.set(d, forKey: Self.key) } else { Store.defaults.removeObject(forKey: Self.key) }
    }
    static let key = "awake"
    /// Once, when Deskhand starts.
    func resume() {
        guard let d = Store.defaults.data(forKey: Self.key), let s = try? JSONDecoder().decode(State.self, from: d), s.on else { return }
        if let u = s.until, u <= Date() { Store.defaults.removeObject(forKey: Self.key) } else { set(true, s.until, now.apps) }
    }
    private func hold() {
        if id != 0 { IOPMAssertionRelease(id); id = 0 }
        guard now.any else { return }
        let kind = Store.shared.now.awakeScreen ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep
        // The end time is given to macOS as well, so it holds even if Deskhand hangs.
        let left = now.apps.isEmpty ? now.until.map { max(1, $0.timeIntervalSinceNow) } ?? 0 : 0
        if IOPMAssertionCreateWithDescription(kind as CFString, "Deskhand keeps this Mac awake" as CFString, nil, nil, nil, left, kIOPMAssertionTimeoutActionRelease as CFString, &id) != kIOReturnSuccess { NSSound.beep(); id = 0; now = State() }
    }

    /// The choices, for Deskhand's menu and the cup's.
    func fill(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ n: Int?) { let i = NSMenuItem(title: t, action: #selector(pick(_:)), keyEquivalent: ""); i.target = self; i.representedObject = n; m.addItem(i) }
        if now.any {
            let i = NSMenuItem(title: "Awake " + now.why.prefix(1).lowercased() + now.why.dropFirst(), action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i)
            add("Turn off", nil); m.addItem(.separator())
        }
        add(Self.label(0), 0); for c in Self.choices { add("For " + Self.label(c), c) }
    }
    @objc private func pick(_ i: NSMenuItem) { if let n = i.representedObject as? Int { start(n) } else { stop() } }
}

/// The cup in the menu bar. Always there while the Mac is kept awake, so nobody has to wonder, and at other times if the user likes.
/// A click turns it on or off, a right click shows for how long.
final class Cup: NSObject {
    static let shared = Cup()
    private var item: NSStatusItem?
    func update() {
        let on = Awake.shared.now.any, had = item != nil
        defer { if had != (item != nil) { BlackBar.shared.attach() } }
        guard on || Store.shared.now.awakeIcon else { if let old = item { DispatchQueue.main.async { NSStatusBar.system.removeStatusItem(old) } }; item = nil; return } // not in the middle of its own click
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength); i.autosaveName = "deskhand.cup"
            i.button?.target = self; i.button?.action = #selector(click); i.button?.sendAction(on: [.leftMouseUp, .rightMouseUp]); item = i
        }
        item?.button?.image = NSImage(systemSymbolName: on ? "cup.and.saucer.fill" : "cup.and.saucer", accessibilityDescription: on ? "Staying awake" : "May sleep")
        item?.button?.toolTip = on ? "Staying awake. \(Awake.shared.now.why). Click to let it sleep" : "Click to keep this Mac awake. Right-click for how long"
    }
    var button: NSStatusBarButton? { item?.button }
    func press() { item?.button?.performClick(nil) }
    @objc private func click() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) {
            let m = NSMenu(); Awake.shared.fill(m); item?.menu = m; item?.button?.performClick(nil); item?.menu = nil
        } else if Awake.shared.now.any { Awake.shared.stop() } else { Awake.shared.start(Store.shared.p.awakeMinutes) }
    }
}
