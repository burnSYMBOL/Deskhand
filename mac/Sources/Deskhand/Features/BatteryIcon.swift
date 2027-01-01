import AppKit
import IOKit.ps

/// The battery on Deskhand's button, looking like macOS' own, and its part of the menu. macOS says when something changes, so nothing is looked at in between.
final class BatteryIcon: NSObject, NSMenuDelegate {
    static let shared = BatteryIcon()
    private(set) var info: Charge.Info?
    private(set) var low = false // red, when macOS itself says that the battery is low

    func update() { info = Store.shared.now.batteryIcon ? Charge.Info.read() : nil; look(); PowerNews.shared.update(); MenuButton.shared.update() }
    func look() { guard info != nil, let i = Charge.Info.read() else { low = false; return }; info = i; low = !i.plugged && IOPSGetBatteryWarningLevel() != kIOPSLowBatteryWarningNone; MenuButton.shared.update() }
    static func words(_ i: Charge.Info) -> String { let p = Store.shared.now; return i.words(limit: p.limitOn && !Charge.full.on ? p.limit : 100) }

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

    /// The battery's own part of the menu.
    func entry() -> NSMenuItem? {
        guard let i = Charge.Info.read() else { return nil }
        let x = NSMenuItem(title: "Battery", action: nil, keyEquivalent: ""), m = NSMenu(); m.delegate = self; x.submenu = m
        x.attributedTitle = { let t = NSMutableAttributedString(string: "Battery", attributes: [.font: NSFont.menuFont(ofSize: 0)]); t.append(NSAttributedString(string: "  \(i.percent)%" + (i.charging ? ", charging" : ""), attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.secondaryLabelColor])); return t }()
        return x
    }
    private var asked = 0
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems(); guard let i = Charge.Info.read() else { return }; let p = Store.shared.p
        func add(_ t: String, _ s: Selector?, on: Bool = false) { let x = NSMenuItem(title: t, action: s, keyEquivalent: ""); x.target = self; x.state = on ? .on : .off; x.isEnabled = s != nil; m.addItem(x) }
        m.autoenablesItems = false
        add("\(i.percent)%, \(Self.words(i).lowercased())", nil)
        if let t = Self.left(i) { add(t, nil) }
        // What is connected by Bluetooth comes a moment later, and nothing is asked while the menu is closed.
        let place = m.numberOfItems; asked += 1; let mine = asked
        DispatchQueue.global(qos: .userInitiated).async { let l = Bluetooth.read(); RunLoop.main.perform(inModes: [.common]) { guard self.asked == mine, !l.isEmpty, m.numberOfItems >= place else { return }
            var n = place; m.insertItem(.separator(), at: n); for d in l { n += 1; let x = NSMenuItem(title: "\(d.name), \(d.text)", action: nil, keyEquivalent: ""); x.isEnabled = false; x.image = NSImage(systemSymbolName: d.symbol, accessibilityDescription: nil); m.insertItem(x, at: n) } } }
        let use = p.batteryUse && !i.plugged ? BatteryUse.shares(BatteryUse.load(), span: 0).apps.filter { $0.part != .old }.prefix(4) : []
        if !use.isEmpty { m.addItem(.separator()); add("Used the most since unplugged", nil); for u in use { add("\(u.name), \(BatteryUse.text(u.percent))", #selector(settings)); m.items.last?.image = u.part.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) } ?? { let g = NSWorkspace.shared.icon(forFile: u.app.path); g.size = NSSize(width: 16, height: 16); return g }() } }
        m.addItem(.separator()); add("Stop charging at \(p.limit)%", #selector(limit), on: p.limitOn)
        if p.limitOn, p.limit < 100, i.percent < 100 || Charge.full.on { add("Charge to 100% just once", #selector(once), on: Charge.full.on) }
        add("Low Power Mode at \(p.lowAt)%", #selector(lowAt), on: p.lowOn)
        m.addItem(.separator()); add("Battery settings…", #selector(settings))
    }
    @objc private func lowAt() { if Store.shared.p.lowOn { Store.shared.p.lowOn = false } else { AppDelegate.shared.showWindow(.battery) } } // turning it on may need the password, which the page explains
    static func left(_ i: Charge.Info) -> String? {
        let s: Double
        if !i.plugged { s = IOPSGetTimeRemainingEstimate() } else if i.charging, let all = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(all)?.takeRetainedValue() as? [CFTypeRef] {
            s = list.compactMap { (IOPSGetPowerSourceDescription(all, $0)?.takeUnretainedValue() as? [String: Any])?[kIOPSTimeToFullChargeKey] as? Double }.max().map { $0 * 60 } ?? 0
        } else { return nil }
        return s > 0 ? time(Int(s / 60)) + (i.plugged ? " until full" : " left") : nil // below zero while macOS still works it out
    }
    static func time(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min" }
    @objc private func limit() { Store.shared.p.limitOn.toggle() }
    @objc private func once() { Charge.once(!Charge.full.on) }
    @objc private func settings() { AppDelegate.shared.showWindow(.battery) }
}
