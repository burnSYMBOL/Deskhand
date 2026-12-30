import AppKit
import IOKit.pwr_mgt

/// Keeps the Mac awake for a while. macOS does all the work: Deskhand only says so once and takes it back at the end.
final class Awake {
    static let shared = Awake()
    struct State: Codable, Equatable { var on = false, until: Date? }
    static let choices = [15, 30, 60, 120, 300, 480]
    static func label(_ minutes: Int) -> String {
        if minutes == 0 { return "Until I turn it off" }
        let (h, m) = (minutes / 60, minutes % 60)
        return [h > 0 ? "\(h) hour\(h == 1 ? "" : "s")" : nil, m > 0 ? "\(m) minute\(m == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: " ")
    }
    private(set) var now = State()
    private var id = IOPMAssertionID(0), end: DispatchSourceTimer?

    /// 0 minutes is until it is turned off.
    func start(_ minutes: Int) { hold(until: minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil) }
    private func hold(until: Date?) {
        let_()
        let left = until?.timeIntervalSinceNow ?? 0
        if until != nil, left <= 0 { stop(); return }
        let kind = Store.shared.now.awakeScreen ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep
        // The end time is given to macOS as well, so it holds even if Deskhand hangs.
        guard IOPMAssertionCreateWithDescription(kind as CFString, "Deskhand keeps this Mac awake" as CFString, nil, nil, nil, left, kIOPMAssertionTimeoutActionRelease as CFString, &id) == kIOReturnSuccess else { NSSound.beep(); stop(); return }
        now = State(on: true, until: until)
        if left > 0 {
            let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(wallDeadline: .now() + left, leeway: .seconds(1)); t.setEventHandler { [weak self] in self?.stop() }
            t.resume(); end = t
        }
        told()
    }
    private func let_() { end?.cancel(); end = nil; if id != 0 { IOPMAssertionRelease(id); id = 0 } }
    func stop() { let_(); if now.on { now = State(); told() } }
    /// Whether the screen stays on too has changed.
    func again() { if now.on { hold(until: now.until) } }
    private func told() { Side.shared.tell(); AppDelegate.shared.updateMenu(); Cup.shared.update() }

    /// The choices, for Deskhand's menu and the cup's.
    func fill(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ n: Int?) { let i = NSMenuItem(title: t, action: #selector(pick(_:)), keyEquivalent: ""); i.target = self; i.representedObject = n; m.addItem(i) }
        if now.on {
            let i = NSMenuItem(title: now.until.map { "Awake until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Awake until you turn it off", action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i)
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
        let on = Awake.shared.now.on, had = item != nil
        defer { if had != (item != nil) { BlackBar.shared.attach() } }
        guard on || Store.shared.now.awakeIcon else { if let old = item { DispatchQueue.main.async { NSStatusBar.system.removeStatusItem(old) } }; item = nil; return } // not in the middle of its own click
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength); i.autosaveName = "deskhand.cup"
            i.button?.target = self; i.button?.action = #selector(click); i.button?.sendAction(on: [.leftMouseUp, .rightMouseUp]); item = i
        }
        item?.button?.image = NSImage(systemSymbolName: on ? "cup.and.saucer.fill" : "cup.and.saucer", accessibilityDescription: on ? "Staying awake" : "May sleep")
        item?.button?.toolTip = on ? "Staying awake\(Awake.shared.now.until.map { " until " + $0.formatted(date: .omitted, time: .shortened) } ?? ""). Click to let it sleep" : "Click to keep this Mac awake. Right-click for how long"
    }
    var button: NSStatusBarButton? { item?.button }
    func press() { item?.button?.performClick(nil) }
    @objc private func click() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) {
            let m = NSMenu(); Awake.shared.fill(m); item?.menu = m; item?.button?.performClick(nil); item?.menu = nil
        } else if Awake.shared.now.on { Awake.shared.stop() } else { Awake.shared.start(Store.shared.p.awakeMinutes) }
    }
}
