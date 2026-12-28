import AppKit
import SwiftUI

/// A color as plain numbers, so the shades can be worked out and tested without a screen.
struct RGB: Equatable {
    var r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(_ hex: UInt32) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }
    /// "#0B5CFF" or "0B5CFF".
    init?(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard t.count == 6, t.allSatisfy(\.isHexDigit), let v = UInt32(t, radix: 16) else { return nil }
        self.init(v)
    }
    var hex: UInt32 { func c(_ x: Double) -> UInt32 { UInt32((min(1, max(0, x)) * 255).rounded()) }; return c(r) << 16 | c(g) << 8 | c(b) }
    var text: String { String(format: "#%06X", hex) }
    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    /// How light it looks, 0 to 1.
    var light: Double { func l(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }; return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b) }
    /// 1 is no difference, 21 is black on white. Small text needs 4.5.
    func contrast(_ o: RGB) -> Double { let a = light, b = o.light; return (max(a, b) + 0.05) / (min(a, b) + 0.05) }
    static let white = RGB(0xFFFFFF), black = RGB(0x000000)
    /// Moves toward `end` only as far as it has to.
    func until(_ end: RGB, _ good: (RGB) -> Bool) -> RGB {
        for i in 0...50 { let c = mix(end, Double(i) / 50); if good(c) { return c } }
        return end
    }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
}

/// Every shade that follows the color the user picked. A very pale or very dark pick is moved just far enough to stay readable.
struct Accent: Equatable {
    static let choices: [(name: String, hex: String)] = [("Electric", "#0B5CFF"), ("Azure", "#0A6EBD"), ("Cobalt", "#2449C9"), ("Ocean", "#1F5FBF"), ("Steel", "#3D6389"), ("Midnight", "#1E3A6E")]
    static let first = choices[0].hex
    static let darkPage = RGB(0x15171C), darkCard = RGB(0x1E2128)

    /// Icons, switches and colored text, on light and on dark.
    let light: RGB, dark: RGB
    /// Filled shapes with white text on them, like the text bar.
    let fill: RGB, fillDark: RGB
    let sceneLight: RGB, sceneDark: RGB, deskTop: RGB, deskBottom: RGB, window: RGB

    init(_ hex: String) {
        let c = RGB(hex) ?? RGB(Self.first)!
        fill = c.until(.black) { $0.contrast(.white) >= 4.5 }
        fillDark = fill.until(.white) { $0.contrast(Self.darkPage) >= 1.6 }
        light = fill
        dark = c.until(.white) { $0.contrast(Self.darkCard) >= 6 }
        sceneLight = c.mix(.white, 0.87); sceneDark = Self.darkPage.mix(.black, 0.3).mix(c, 0.05)
        deskTop = c.mix(.black, 0.45); deskBottom = c.mix(.black, 0.75); window = c.mix(.white, 0.42)
    }
    private static let lock = NSLock()
    private static var last: (String, Accent)?
    static var now: Accent {
        let h = Store.shared.now.accent
        lock.lock(); defer { lock.unlock() }
        if let l = last, l.0 == h { return l.1 }
        let a = Accent(h); last = (h, a); return a
    }
}

extension Color {
    init(light: RGB, dark: RGB) { self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark.ns : light.ns }) }
    /// On, allowed, moving.
    static var brand: Color { let a = Accent.now; return Color(light: a.light, dark: a.dark) }
    /// Filled, with white text on it.
    static var brandDeep: Color { let a = Accent.now; return Color(light: a.fill, dark: a.fillDark) }
    static var scene: Color { let a = Accent.now; return Color(light: a.sceneLight, dark: a.sceneDark) }
}

/// Picks the color of the whole app: a few ready ones, or any other.
struct AccentPicker: View {
    @ObservedObject var store = Store.shared
    private var custom: Bool { !Accent.choices.contains { $0.hex == store.p.accent } }
    var body: some View {
        HStack(spacing: 9) {
            ForEach(Accent.choices, id: \.hex) { c in
                let on = store.p.accent == c.hex
                Button { store.p.accent = c.hex } label: {
                    Circle().fill(RGB(c.hex)!.color).frame(width: 22, height: 22)
                        .overlay { if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) } }
                        .overlay(Circle().strokeBorder(.primary.opacity(0.15))).padding(3).overlay(Circle().strokeBorder(on ? Color.brand : .clear, lineWidth: 2)).contentShape(Circle())
                }
                .buttonStyle(.plain).help(c.name).accessibilityLabel(c.name).accessibilityAddTraits(on ? .isSelected : [])
            }
            Color.line.frame(width: 1, height: 22)
            Text("Any color").font(.system(size: 12.5)).fixedSize()
            ColorPicker("Any color", selection: Binding(get: { (RGB(store.p.accent) ?? RGB(Accent.first)!).color }, set: { c in
                if let n = NSColor(c).usingColorSpace(.sRGB) { store.p.accent = RGB(n.redComponent, n.greenComponent, n.blueComponent).text }
            }), supportsOpacity: false).labelsHidden().fixedSize()
            if custom { Button("Reset") { store.p.accent = Accent.first }.controlSize(.small).fixedSize() }
        }
        .fixedSize()
    }
}
