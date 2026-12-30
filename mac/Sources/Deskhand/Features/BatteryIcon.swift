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

    /// The number is dark on the filled part and light on the empty part, so it can be read at any level. In the menu bar's own color.
    static func picture(_ percent: Int, _ sign: Charge.Info.Sign) -> NSImage {
        let text = NSAttributedString(string: "\(percent)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.black]), t = text.size()
        let mark: NSImage? = sign == .none ? nil : NSImage(systemSymbolName: sign == .charging ? "bolt.fill" : "powerplug.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 7.5, weight: .bold))
        let m = mark?.size ?? .zero, wide = m.width > 0 ? t.width + m.width + 1 : t.width, body = NSRect(x: 0.5, y: 2.5, width: max(26, ceil(wide) + 9), height: 13)
        let i = NSImage(size: NSSize(width: body.width + 4, height: 18), flipped: false) { _ in
            let c = NSGraphicsContext.current!, inside = body.insetBy(dx: 1.75, dy: 1.75), level = inside.width * CGFloat(min(max(percent, 0), 100)) / 100
            let shell = NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4); shell.lineWidth = 1; NSColor.black.withAlphaComponent(0.45).set(); shell.stroke()
            NSBezierPath(roundedRect: NSRect(x: body.maxX + 1.3, y: body.midY - 2.2, width: 1.7, height: 4.4), xRadius: 0.85, yRadius: 0.85).fill()
            func words() { let x = body.midX - wide / 2; text.draw(at: NSPoint(x: x, y: body.midY - t.height / 2)); if let mark { mark.draw(in: NSRect(x: x + t.width + 1, y: body.midY - m.height / 2, width: m.width, height: m.height), from: .zero, operation: c.compositingOperation, fraction: 1) } }
            let full = NSRect(x: 0, y: 0, width: inside.minX + level, height: 18), rest = NSRect(x: full.maxX, y: 0, width: 60, height: 18)
            c.saveGraphicsState(); full.clip(); NSColor.black.set(); NSBezierPath(roundedRect: inside, xRadius: 2.6, yRadius: 2.6).fill(); c.compositingOperation = .destinationOut; words(); c.restoreGraphicsState()
            c.saveGraphicsState(); rest.clip(); c.compositingOperation = .sourceOver; words(); c.restoreGraphicsState()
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
