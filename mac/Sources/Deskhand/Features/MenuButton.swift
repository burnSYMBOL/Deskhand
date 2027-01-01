import AppKit

/// Deskhand's one button in the menu bar. It shows what the user picked: Deskhand's own sign, the day, the battery, or any of them together. A click opens the menu.
/// It is a single picture, drawn again only when one of its parts changed.
final class MenuButton {
    static let shared = MenuButton()
    private(set) var item: NSStatusItem?
    private var shown = "", shade: NSKeyValueObservation?
    var button: NSStatusBarButton? { item?.button }

    struct Faces: Equatable {
        var hand = true, day: Int?, date: String?, battery: Int?, sign = Charge.Info.Sign.none, low = false
        var none: Bool { !hand && day == nil && date == nil && battery == nil }
        /// What someone who can't see the picture hears.
        var words: String { ([hand || none ? "Deskhand" : nil, date ?? day.map { "Day \($0)" }, battery.map { "Battery \($0) percent" }] as [String?]).compactMap { $0 }.joined(separator: ", ") }
    }
    static func faces(_ p: Prefs, _ b: Charge.Info?, low: Bool, now: Date = Date()) -> Faces {
        Faces(hand: p.menuIcon, day: p.calendarOn && !p.calendarText ? Calendar.current.component(.day, from: now) : nil, date: p.calendarOn && p.calendarText ? now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) : nil,
              battery: p.batteryIcon ? b?.percent : nil, sign: b?.sign ?? .none, low: low)
    }

    /// On the main thread. After a change of the settings, the day or the battery.
    func update(_ menu: NSMenuDelegate = AppDelegate.shared) {
        let f = Self.faces(Store.shared.p, BatteryIcon.shared.info, low: BatteryIcon.shared.low), had = item != nil
        defer { if had != (item != nil) { BlackBar.shared.attach() } }
        guard !f.none else { shade = nil; if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; shown = ""; return }
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength), m = NSMenu(); i.autosaveName = "deskhand.button"; m.delegate = menu; i.menu = m; item = i
            shade = i.button?.observe(\.effectiveAppearance) { [weak self] _, _ in DispatchQueue.main.async { if BatteryIcon.shared.low { self?.update() } } } // only a red battery has to know the color around it
        }
        let key = "\(f) \(f.low && dark)"; guard key != shown else { return }; shown = key
        button?.image = Self.picture(f, dark: dark); button?.imagePosition = .imageOnly; button?.setAccessibilityLabel(f.words); button?.toolTip = tip(f)
    }
    private func tip(_ f: Faces) -> String {
        var l = [String](); if f.day != nil || f.date != nil { l.append(Date().formatted(date: .complete, time: .omitted)) }
        if let i = BatteryIcon.shared.info, f.battery != nil { l.append("\(i.percent)%, \(BatteryIcon.words(i).lowercased())") }; return l.isEmpty ? "Deskhand" : l.joined(separator: "\n")
    }
    /// Whether the menu bar has white text.
    var dark: Bool { button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false }

    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    static func picture(_ f: Faces, dark: Bool = false) -> NSImage {
        let ink = f.low && dark ? NSColor.white : .black; var parts: [(size: NSSize, draw: (NSRect) -> Void)] = []
        func image(_ i: NSImage) { parts.append((i.size, { r in
            guard f.low, i.isTemplate else { i.draw(in: r); return } // a picture with red in it gets no color from macOS
            NSImage(size: i.size, flipped: false) { q in i.draw(in: q); ink.set(); q.fill(using: .sourceIn); return true }.draw(in: r)
        })) }
        func text(_ t: String) { let a = NSAttributedString(string: t, attributes: [.font: font, .foregroundColor: ink]), z = a.size(); parts.append((NSSize(width: ceil(z.width), height: ceil(z.height)), { a.draw(at: $0.origin) })) }
        if f.hand { image(AppDelegate.glyph()) }
        if let d = f.day { image(MenuCalendar.icon(d)) } else if let d = f.date { text(d) }
        if let b = f.battery { text("\(b)%"); image(BatteryIcon.picture(b, f.sign, low: f.low, dark: dark)) }
        // The percentage belongs to the battery, so it stands closer to it.
        func gap(_ n: Int) -> CGFloat { n == 0 ? 0 : f.battery != nil && n == parts.count - 1 ? 4 : 7 }
        let w = parts.indices.reduce(CGFloat(0)) { $0 + gap($1) + parts[$1].size.width }, i = NSImage(size: NSSize(width: w, height: 18), flipped: false) { _ in
            var x: CGFloat = 0; for (n, p) in parts.enumerated() { x += gap(n); p.draw(NSRect(x: x, y: ((18 - p.size.height) / 2).rounded(), width: p.size.width, height: p.size.height)); x += p.size.width }; return true
        }
        i.isTemplate = !f.low; return i
    }
}
