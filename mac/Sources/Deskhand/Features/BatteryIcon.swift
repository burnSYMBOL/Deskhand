import AppKit
import IOKit.ps

/// The battery in the menu bar, looking like macOS' own, with the percentage next to it. macOS says when something changes, so nothing is looked at in between.
final class BatteryIcon: NSObject, NSMenuDelegate {
    static let shared = BatteryIcon()
    private var item: NSStatusItem?, source: CFRunLoopSource?
    private(set) var info: Charge.Info?
    var button: NSStatusBarButton? { item?.button }

    func update() {
        guard Store.shared.now.batteryIcon, let i = Charge.Info.read() else {
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }; source = nil
            if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; shade = nil; info = nil; return
        }
        if item == nil {
            let n = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); n.autosaveName = "deskhand.battery"; n.button?.setAccessibilityIdentifier("battery")
            let m = NSMenu(); m.delegate = self; n.menu = m; item = n
            shade = n.button?.observe(\.effectiveAppearance) { [weak self] _, _ in DispatchQueue.main.async { guard let s = self, s.low, let i = s.info else { return }; s.button?.image = Self.picture(i.percent, i.sign, low: true, dark: s.dark) } }
        }
        if source == nil, let s = IOPSNotificationCreateRunLoopSource({ _ in BatteryIcon.shared.look() }, nil)?.takeRetainedValue() { source = s; CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode) }
        show(i)
    }
    private func look() { if item != nil, let i = Charge.Info.read() { show(i) } }
    /// Only draws when the picture would be another one.
    private func show(_ i: Charge.Info) {
        let was = info, wasLow = low; info = i; low = !i.plugged && IOPSGetBatteryWarningLevel() != kIOPSLowBatteryWarningNone
        guard was.map({ $0.percent != i.percent || $0.sign != i.sign }) ?? true || wasLow != low || button?.image == nil else { return }
        button?.image = low ? Self.picture(i.percent, i.sign, low: true, dark: dark) : Self.picture(i.percent, i.sign); button?.imagePosition = .imageTrailing; button?.font = Self.font; button?.title = "\(i.percent)%"; let p = Store.shared.now
        button?.toolTip = "\(i.percent)%, \(i.words(limit: p.limitOn ? p.limit : 100).lowercased())"; button?.setAccessibilityLabel("Battery \(i.percent) percent")
    }
    /// Whether the menu bar has white text. Only the red battery needs to know, macOS colors the other one.
    var dark: Bool { button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false }
    private var shade: NSKeyValueObservation?
    private var low = false // red, when macOS itself says that the battery is low
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    /// Apple's own pieces, read from the Mac this runs on. None of them come with Deskhand.
    private static let apple = Bundle(path: "/System/Library/CoreServices/ControlCenter.app")
    static func piece(_ n: String) -> NSImage? { apple?.image(forResource: "battery-" + n) }
    /// The battery as macOS draws it. Should a piece be missing one day, a drawn one looks nearly the same.
    static func picture(_ percent: Int, _ sign: Charge.Info.Sign, low: Bool = false, dark: Bool = false) -> NSImage {
        let body = NSRect(x: 0, y: 2, width: 23, height: 12), name = sign == .charging ? "bolt" : "plug"
        let i = NSImage(size: NSSize(width: 26, height: 16), flipped: false) { _ in
            let ink = low && dark ? NSColor.white : .black
            func put(_ n: String, _ r: NSRect, _ how: NSCompositingOperation = .sourceOver) -> Bool {
                guard let p = piece(n) else { return false }
                let t = !low || how != .sourceOver ? p : NSImage(size: p.size, flipped: false) { q in p.draw(in: q); ink.set(); q.fill(using: .sourceIn); return true }
                t.draw(in: r, from: .zero, operation: how, fraction: 1); return true
            }
            if !put("outline", body) { let o = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5); ink.withAlphaComponent(0.5).set(); o.stroke() }
            if !put("cap", NSRect(x: 24, y: 2, width: 2, height: 12)) { ink.withAlphaComponent(0.6).set(); NSBezierPath(roundedRect: NSRect(x: 24, y: 6, width: 1.5, height: 4), xRadius: 0.75, yRadius: 0.75).fill() }
            let c = NSGraphicsContext.current!, inside = body.insetBy(dx: 2, dy: 2), w = max(2, inside.width * CGFloat(min(max(percent, 0), 100)) / 100)
            c.saveGraphicsState(); NSBezierPath(rect: NSRect(x: inside.minX, y: 0, width: w, height: 16)).addClip(); (low ? NSColor.systemRed : ink).set(); NSBezierPath(roundedRect: inside, xRadius: 2, yRadius: 2).fill(); c.restoreGraphicsState()
            if sign != .none {
                let r = NSRect(x: body.midX - 5.5, y: 1, width: 11, height: 14)
                if !(put(name + "-mask", r, .destinationOut) && put(name, r)) { NSImage(systemSymbolName: sign == .charging ? "bolt.fill" : "powerplug.fill", accessibilityDescription: nil)?.draw(in: r.insetBy(dx: 2, dy: 1)) }
            }
            return true
        }
        i.isTemplate = !low; return i
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems(); guard let i = Charge.Info.read() else { return }; let p = Store.shared.p
        func add(_ t: String, _ s: Selector?, on: Bool = false) { let x = NSMenuItem(title: t, action: s, keyEquivalent: ""); x.target = self; x.state = on ? .on : .off; x.isEnabled = s != nil; m.addItem(x) }
        m.autoenablesItems = false
        add("\(i.percent)%, \(i.words(limit: p.limitOn ? p.limit : 100).lowercased())", nil)
        if let t = Self.left(i) { add(t, nil) }
        let use = p.batteryUse && !i.plugged ? BatteryUse.shares(BatteryUse.load(), span: 0).apps.prefix(3) : []
        if !use.isEmpty { m.addItem(.separator()); add("Used the most since unplugged", nil); for u in use { add("\(u.app.name), \(BatteryUse.text(u.percent))", #selector(settings)); m.items.last?.image = { let g = NSWorkspace.shared.icon(forFile: u.app.path); g.size = NSSize(width: 16, height: 16); return g }() } }
        m.addItem(.separator()); add("Stop charging at \(p.limit)%", #selector(limit), on: p.limitOn)
        if p.limitOn, p.limit < 100, i.plugged, i.percent < 100 { add("Charge to 100% this time", #selector(once)) }
        m.addItem(.separator()); add("Battery settings…", #selector(settings))
    }
    static func left(_ i: Charge.Info) -> String? {
        let s: Double
        if !i.plugged { s = IOPSGetTimeRemainingEstimate() } else if i.charging, let all = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(all)?.takeRetainedValue() as? [CFTypeRef] {
            s = list.compactMap { (IOPSGetPowerSourceDescription(all, $0)?.takeUnretainedValue() as? [String: Any])?[kIOPSTimeToFullChargeKey] as? Double }.max().map { $0 * 60 } ?? 0
        } else { return nil }
        return s > 0 ? time(Int(s / 60)) + (i.plugged ? " until full" : " left") : nil // below zero while macOS still works it out
    }
    static func time(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min" }
    @objc private func limit() { Store.shared.p.limitOn.toggle() }
    @objc private func once() { Charge.once() }
    @objc private func settings() { AppDelegate.shared.showWindow(.battery) }
}
