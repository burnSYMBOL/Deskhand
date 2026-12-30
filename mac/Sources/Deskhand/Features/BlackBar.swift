import AppKit

/// Makes the menu bar black so the notch disappears in it. A black strip lies between the wallpaper and the menu bar, so any wallpaper works, moving ones too.
/// macOS picks black or white menu text from the wallpaper itself. Only when that gives black text, the picture is swapped for a copy with a black top.
final class BlackBar: NSObject {
    static let shared = BlackBar()
    private var strips: [NSWindow] = [], seen: NSKeyValueObservation?, probe: NSStatusItem?, swapped = false
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Deskhand/Wallpapers")
    /// The user's own picture for each copy.
    private var originals: [String: String] { get { Store.defaults.dictionary(forKey: "wallpapers") as? [String: String] ?? [:] } set { Store.defaults.set(newValue, forKey: "wallpapers") } }
    static func hasNotch(_ s: NSScreen) -> Bool { s.safeAreaInsets.top > 0 }
    static func height(_ s: NSScreen) -> CGFloat { max(s.frame.maxY - s.visibleFrame.maxY, s.safeAreaInsets.top) }

    /// The shape of the strip: the bar, and under it the two rounded corners a screen without a notch would have.
    static func shape(width w: CGFloat, bar: CGFloat, round r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: bar + r)); p.addLine(to: CGPoint(x: w, y: bar + r)); p.addLine(to: CGPoint(x: w, y: 0))
        if r > 0 { p.addArc(tangent1End: CGPoint(x: w, y: r), tangent2End: CGPoint(x: w - r, y: r), radius: r); p.addLine(to: CGPoint(x: r, y: r)); p.addArc(tangent1End: CGPoint(x: 0, y: r), tangent2End: CGPoint(x: 0, y: 0), radius: r) } else { p.addLine(to: .zero) }
        p.closeSubpath(); return p
    }
    func update() {
        strips.forEach { $0.orderOut(nil) }; strips = []
        let p = Store.shared.now
        guard p.blackBar else { attach(); restore(); return }
        for s in NSScreen.screens where !p.blackNotchOnly || Self.hasNotch(s) {
            let h = Self.height(s), r: CGFloat = p.blackRound ? 12 : 0
            guard h > 0 else { continue } // the menu bar hides itself there
            let w = NSWindow(contentRect: NSRect(x: s.frame.minX, y: s.frame.maxY - h - r, width: s.frame.width, height: h + r), styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) + 1); w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]; w.animationBehavior = .none
            let v = NSView(), l = CAShapeLayer(); l.path = Self.shape(width: s.frame.width, bar: h, round: r); l.fillColor = .black; v.layer = l; v.wantsLayer = true; w.contentView = v
            w.orderFrontRegardless(); strips.append(w)
        }
        attach()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.checkText() }
    }
    /// One of Deskhand's own icons tells whether the menu text is black or white. Only when all of them are hidden an empty place is added, which leaves a small gap.
    func attach() {
        seen = nil; watched = nil
        let icon = AppDelegate.shared.menuButton ?? MenuCalendar.shared.button ?? BatteryIcon.shared.button ?? Cup.shared.button, on = Store.shared.now.blackBar
        if !on || icon != nil { if let probe { NSStatusBar.system.removeStatusItem(probe) }; probe = nil } else if probe == nil { probe = NSStatusBar.system.statusItem(withLength: 0) }
        guard on else { return }
        watched = icon ?? probe?.button
        seen = watched?.observe(\.effectiveAppearance) { [weak self] _, _ in DispatchQueue.main.async { self?.checkText() } }
    }
    private weak var watched: NSStatusBarButton?
    var darkText: Bool { watched.map { $0.effectiveAppearance.bestMatch(from: [.vibrantLight, .vibrantDark, .aqua, .darkAqua]).map { $0 == .vibrantLight || $0 == .aqua } ?? false } ?? false }
    var covered: Int { strips.count }

    /// Another space came up, or the menu text changed its color.
    func checkText() {
        guard Store.shared.now.blackBar else { restore(); return }
        guard darkText else { return }
        for s in NSScreen.screens where !Store.shared.now.blackNotchOnly || Self.hasNotch(s) {
            guard let u = NSWorkspace.shared.desktopImageURL(for: s), !u.path.hasPrefix(Self.folder.path) else { continue }
            let opts = NSWorkspace.shared.desktopImageOptions(for: s) ?? [:], size = CGSize(width: s.frame.width * s.backingScaleFactor, height: s.frame.height * s.backingScaleFactor), bar = Self.height(s) * s.backingScaleFactor
            DispatchQueue.global(qos: .utility).async {
                guard let copy = Self.copy(u, size: size, bar: bar) else { return } // a video or color: nothing to swap
                DispatchQueue.main.async { guard Store.shared.now.blackBar else { return }; self.originals[copy.path] = u.path; try? NSWorkspace.shared.setDesktopImageURL(copy, for: s, options: opts) }
            }
        }
    }
    /// The picture as it fills the screen, with a black top.
    static func copy(_ u: URL, size: CGSize, bar: CGFloat, to dir: URL = folder) -> URL? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let k = max(size.width / CGFloat(i.width), size.height / CGFloat(i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k
        c.interpolationQuality = .high; c.draw(i, in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        c.setFillColor(.black); c.fill(CGRect(x: 0, y: size.height - bar, width: size.width, height: bar))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        var hash: UInt64 = 5381; for b in "\(u.path)|\(stamp)|\(size)|\(bar)".utf8 { hash = hash &* 33 ^ UInt64(b) }
        let to = dir.appendingPathComponent(String(hash, radix: 16) + ".jpg")
        guard let out = c.makeImage(), let d = CGImageDestinationCreateWithURL(to as CFURL, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, out, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(d) ? to : nil
    }
    /// Puts the user's own picture back wherever a copy is showing. macOS only lets this happen for the space on screen, so others follow when they come up.
    func restore() {
        let o = originals; guard !o.isEmpty else { return }
        for s in NSScreen.screens { if let u = NSWorkspace.shared.desktopImageURL(for: s), let mine = o[u.path], FileManager.default.fileExists(atPath: mine) { try? NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: mine), for: s, options: NSWorkspace.shared.desktopImageOptions(for: s) ?? [:]) } }
    }
}
