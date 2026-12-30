import AppKit
import IOKit.ps

/// The battery in the menu bar, with the percentage inside. macOS says when something changes, so nothing is looked at in between.
final class BatteryIcon: NSObject, NSMenuDelegate {
    static let shared = BatteryIcon()
    private var item: NSStatusItem?, source: CFRunLoopSource?
    private(set) var info: Charge.Info?
    var button: NSStatusBarButton? { item?.button }

    func update() {
        guard Store.shared.now.batteryIcon, let i = Charge.Info.read() else {
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }; source = nil
            if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; info = nil; return
        }
        if item == nil {
            let n = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); n.autosaveName = "deskhand.battery"; n.button?.setAccessibilityIdentifier("battery")
            let m = NSMenu(); m.delegate = self; n.menu = m; item = n
        }
        if source == nil, let s = IOPSNotificationCreateRunLoopSource({ _ in BatteryIcon.shared.look() }, nil)?.takeRetainedValue() { source = s; CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode) }
        show(i)
    }
    private func look() { if item != nil, let i = Charge.Info.read() { show(i) } }
    /// Only draws when the picture would be another one.
    private func show(_ i: Charge.Info) {
        let was = info; info = i; guard was.map({ $0.percent != i.percent || $0.sign != i.sign }) ?? true || button?.image == nil else { return }
        button?.image = Self.picture(i.percent, i.sign); let p = Store.shared.now
        button?.toolTip = "\(i.percent)%, \(i.words(limit: p.limitOn ? p.limit : 100).lowercased())"; button?.setAccessibilityLabel("Battery \(i.percent) percent")
    }

    /// A solid number on a lighter level, so it can be read at any percentage. In the menu bar's own color.
    static func picture(_ percent: Int, _ sign: Charge.Info.Sign) -> NSImage {
        let text = NSAttributedString(string: "\(percent)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.black]), t = text.size()
        let mark: NSImage? = sign == .none ? nil : NSImage(systemSymbolName: sign == .charging ? "bolt.fill" : "powerplug.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 7.5, weight: .bold))
        let m = mark?.size ?? .zero, wide = m.width > 0 ? t.width + m.width + 1 : t.width, body = NSRect(x: 0.5, y: 2.5, width: max(26, ceil(wide) + 9), height: 13)
        let i = NSImage(size: NSSize(width: body.width + 4, height: 18), flipped: false) { _ in
            let c = NSGraphicsContext.current!, inside = body.insetBy(dx: 1.75, dy: 1.75), level = inside.width * CGFloat(min(max(percent, 0), 100)) / 100
            let shell = NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4); shell.lineWidth = 1; NSColor.black.withAlphaComponent(0.6).set(); shell.stroke()
            NSBezierPath(roundedRect: NSRect(x: body.maxX + 1.3, y: body.midY - 2.2, width: 1.7, height: 4.4), xRadius: 0.85, yRadius: 0.85).fill()
            c.saveGraphicsState(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: inside.minX + level, height: 18)).setClip(); NSColor.black.withAlphaComponent(0.36).set(); NSBezierPath(roundedRect: inside, xRadius: 2.6, yRadius: 2.6).fill(); c.restoreGraphicsState()
            let x = body.midX - wide / 2; text.draw(at: NSPoint(x: x, y: body.midY - t.height / 2)); mark?.draw(in: NSRect(x: x + t.width + 1, y: body.midY - m.height / 2, width: m.width, height: m.height))
            return true
        }
        i.isTemplate = true; return i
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
