import AppKit
import Metal

/// Uses the light an XDR screen keeps back for HDR video for everything else too. One see-through pixel with HDR content makes macOS open that range, and the
/// screen's color table then lifts every color into it. The pixel is drawn once and macOS says when the range changes, so nothing runs in between.
/// The table belongs to this program: when it ends, for whatever reason, macOS puts the normal one back.
final class Bright {
    static let shared = Bright()
    static let least = 1.1, most = 1.6
    typealias Table = [[CGGammaValue]]
    private var pixels: [CGDirectDisplayID: NSWindow] = [:], normal: [CGDirectDisplayID: Table] = [:]
    private(set) var level: [CGDirectDisplayID: Double] = [:] // how far each screen is lifted
    private(set) var tone: [CGDirectDisplayID: [Double]] = [:] // what each color is multiplied with in all: the lift and the night light
    private var tokens: [Any] = []
    var on: Bool { !pixels.isEmpty }

    /// Built-in XDR screens can go to 16 times white, ordinary ones only to about twice. Other makers' HDR screens handle such a table in ways nobody can foresee.
    static func able(builtIn: Bool, name: String, range: Double) -> Bool { builtIn ? range >= 8 : name.contains("XDR") && range > 2 }
    static func able(_ s: NSScreen) -> Bool { able(builtIn: CGDisplayIsBuiltin(s.id) != 0, name: s.localizedName, range: s.maximumPotentialExtendedDynamicRangeColorComponentValue) }
    static var possible: Bool { NSScreen.screens.contains(where: able) }
    /// How far colors can be lifted without losing the brightest ones. The table works before the screen's own curve, which is about a power of 2.2.
    static func lift(_ wanted: Double, range: Double) -> Double { max(1, min(wanted, most, pow(max(1, range), 1 / 2.2))) }

    /// On the main thread. After a change of the settings, the screens or the power source.
    func update() {
        let p = Store.shared.now, want = p.brightOn && (p.brightBattery || Charge.Info.read()?.plugged ?? true)
        let screens = want ? NSScreen.screens.filter(Self.able) : []
        for id in pixels.keys where !screens.contains(where: { $0.id == id }) { end(id) }
        if !want { Panel.putBack() }
        for id in Array(normal.keys) where pixels[id] == nil && (tint == Night.none || !NSScreen.screens.contains { $0.id == id }) { end(id) }
        guard !screens.isEmpty || tint != Night.none else { tokens.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }; tokens = []; return }
        if tokens.isEmpty {
            tokens = [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification].map { NSWorkspace.shared.notificationCenter.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in self?.fit() } }
            tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.update() })
        }
        for s in screens where pixels[s.id] == nil { if let w = Self.pixel(s) { normal[s.id] = Self.table(s.id); pixels[s.id] = w; Panel.full(s.id) } }
        if tint != Night.none { for s in NSScreen.screens where normal[s.id] == nil { normal[s.id] = Self.table(s.id) } }
        fit()
    }
    /// The night light's color, which goes into the same table.
    var tint = Night.none { didSet { if tint != oldValue { update() } } }
    /// Lifts the colors as far as the screen allows right now. macOS takes some of the range away when the screen gets hot.
    private func fit() {
        for s in NSScreen.screens {
            guard let now = Self.table(s.id), var base = normal[s.id] else { continue }; let w = pixels[s.id]
            let k = w == nil ? 1 : Self.lift(Store.shared.now.brightLevel, range: s.maximumExtendedDynamicRangeColorComponentValue), all = tint.map { $0 * k }, had = tone[s.id] ?? Night.none
            let corner = NSPoint(x: s.frame.minX, y: s.frame.maxY - 1); if let w, w.frame.origin != corner { w.setFrameOrigin(corner) }
            let ours = Self.same(now, base, had)
            if !ours { base = now; normal[s.id] = now } // a new color profile, or macOS started over after sleep
            level[s.id] = k; if ours, zip(all, had).allSatisfy({ abs($0 - $1) < 0.001 }) { continue }
            tone[s.id] = all; Self.set(s.id, base, all)
        }
    }
    private func end(_ id: CGDirectDisplayID) {
        if let t = normal[id], let now = Self.table(id), Self.same(now, t, tone[id] ?? Night.none) { Self.set(id, t, tint) }
        pixels[id]?.orderOut(nil); pixels[id] = nil; level[id] = nil; if tint == Night.none { normal[id] = nil; tone[id] = nil } else { tone[id] = tint }
    }
    /// Deskhand closes.
    func stop() { tint = Night.none; for id in Array(normal.keys) { end(id) }; Panel.putBack() }

    // MARK: The color table. Only one with 256 steps may go past full: macOS cuts a finer one off there.

    private static func table(_ id: CGDirectDisplayID) -> Table? {
        var r = [CGGammaValue](repeating: 0, count: 256), g = r, b = r, n: UInt32 = 0
        return CGGetDisplayTransferByTable(id, 256, &r, &g, &b, &n) == .success && n == 256 ? [r, g, b] : nil
    }
    private static func set(_ id: CGDirectDisplayID, _ t: Table, _ k: [Double]) { let x = zip(t, k).map { c, k in c.map { $0 * Float(k) } }; CGSetDisplayTransferByTable(id, 256, x[0], x[1], x[2]) }
    /// Whether the screen still has the table Deskhand gave it. Goes by the middle, which is never cut off.
    static func same(_ now: Table, _ base: Table, _ k: [Double]) -> Bool { (0..<3).allSatisfy { c in [64, 128].allSatisfy { abs(now[c][$0] - base[c][$0] * Float(k[c])) < 0.004 } } }

    private static func pixel(_ s: NSScreen) -> NSWindow? {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        let w = NSWindow(contentRect: NSRect(x: s.frame.minX, y: s.frame.maxY - 1, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false; w.sharingType = .none
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]; w.animationBehavior = .none
        let l = CAMetalLayer(), v = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        l.device = d; l.pixelFormat = .rgba16Float; l.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3); l.wantsExtendedDynamicRangeContent = true; l.isOpaque = false; l.drawableSize = CGSize(width: 1, height: 1)
        v.layer = l; v.wantsLayer = true; w.contentView = v; w.orderFrontRegardless()
        guard let to = l.nextDrawable(), let c = q.makeCommandBuffer() else { w.orderOut(nil); return nil }
        let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = to.texture; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store; p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let e = c.makeRenderCommandEncoder(descriptor: p) else { w.orderOut(nil); return nil }
        e.endEncoding(); c.present(to); c.commit(); return w
    }

    /// The ordinary brightness: all the way up and not lowered in dim light, for as long as the screen is extra bright. What it was is kept on disk, so it comes back even after a crash.
    enum Panel {
        private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
        private static func f<T>(_ n: String, _: T.Type) -> T? { dlsym(lib, "DisplayServices" + n).map { unsafeBitCast($0, to: T.self) } }
        private typealias GetF = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        private typealias SetF = @convention(c) (CGDirectDisplayID, Float) -> Int32
        private typealias GetB = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32
        private typealias SetB = @convention(c) (CGDirectDisplayID, Bool) -> Int32
        static func brightness(_ id: CGDirectDisplayID) -> Float? { var b: Float = 0; return f("GetBrightness", GetF.self)?(id, &b) == 0 ? b : nil }
        static func set(_ id: CGDirectDisplayID, _ b: Float) { _ = f("SetBrightness", SetF.self)?(id, b) }
        static func auto(_ id: CGDirectDisplayID) -> Bool? { var b = false; return f("AmbientLightCompensationEnabled", GetB.self)?(id, &b) == 0 ? b : nil }
        static func setAuto(_ id: CGDirectDisplayID, _ on: Bool) { _ = f("EnableAmbientLightCompensation", SetB.self)?(id, on) }

        static let key = "brightWas"
        private static var was: [String: [Double]] { get { Store.defaults.dictionary(forKey: key) as? [String: [Double]] ?? [:] } set { if newValue.isEmpty { Store.defaults.removeObject(forKey: key) } else { Store.defaults.set(newValue, forKey: key) } } }
        static func full(_ id: CGDirectDisplayID) {
            guard let b = brightness(id) else { return }; let a = auto(id) ?? false
            if was["\(id)"] == nil { was["\(id)"] = [Double(b), a ? 1 : 0] }
            if a { setAuto(id, false) }; set(id, 1)
        }
        static func putBack() {
            let all = was; guard !all.isEmpty else { return }; was = [:]
            for (n, w) in all { guard let id = CGDirectDisplayID(n), w.count == 2, let b = brightness(id) else { continue }; if b > 0.98 { set(id, Float(w[0])) }; if w[1] == 1 { setAuto(id, true) } } // one the user chose in the meantime stays
        }
    }
}

extension NSScreen { var id: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 } }
