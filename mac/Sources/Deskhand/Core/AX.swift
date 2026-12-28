import AppKit
import CPriv

/// Small helpers around the accessibility API, which is how one app moves, reads and closes another app's windows.
struct AX {
    let el: AXUIElement
    init(_ el: AXUIElement) { self.el = el }
    init(pid: pid_t, timeout: Float = 0.25) {
        el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, timeout)
    }

    /// macOS answers questions about our own windows right on the asking thread, and a window sized anywhere but on the main thread keeps its old contents.
    private func safely<T>(_ f: () -> T) -> T { !Thread.isMainThread && pid == getpid() ? DispatchQueue.main.sync(execute: f) : f() }

    func raw(_ name: String) -> CFTypeRef? {
        safely { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil }
    }
    func string(_ name: String) -> String? { raw(name) as? String }
    func bool(_ name: String) -> Bool? { raw(name) as? Bool }
    func child(_ name: String) -> AX? {
        guard let v = raw(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AX(v as! AXUIElement)
    }
    func children(_ name: String = "AXChildren") -> [AX] { (raw(name) as? [AXUIElement] ?? []).map(AX.init) }
    func param(_ name: String, _ arg: CFTypeRef) -> CFTypeRef? {
        safely { var v: CFTypeRef?; return AXUIElementCopyParameterizedAttributeValue(el, name as CFString, arg, &v) == .success ? v : nil }
    }
    func canSet(_ name: String) -> Bool {
        safely { var b: DarwinBoolean = false; return AXUIElementIsAttributeSettable(el, name as CFString, &b) == .success && b.boolValue }
    }
    @discardableResult func set(_ name: String, _ v: CFTypeRef) -> Bool { safely { AXUIElementSetAttributeValue(el, name as CFString, v) == .success } }
    @discardableResult func press() -> Bool { act(kAXPressAction) }
    @discardableResult func act(_ name: String) -> Bool { safely { AXUIElementPerformAction(el, name as CFString) == .success } }

    static func rect(_ v: CFTypeRef?) -> CGRect? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        return AXValueGetValue(v as! AXValue, .cgRect, &r) ? r : nil
    }

    /// Where the element is, measured from the top left of the main screen.
    var frame: CGRect? {
        if let r = AX.rect(raw("AXFrame")) { return r }
        guard let p = raw("AXPosition"), let s = raw("AXSize") else { return nil }
        var o = CGPoint.zero, z = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
        return CGRect(origin: o, size: z)
    }
    func move(to p: CGPoint) { var p = p; if let v = AXValueCreate(.cgPoint, &p) { set("AXPosition", v) } }
    func resize(to s: CGSize) { var s = s; if let v = AXValueCreate(.cgSize, &s) { set("AXSize", v) } }

    var pid: pid_t { var p: pid_t = 0; AXUIElementGetPid(el, &p); return p }
    var role: String { string("AXRole") ?? "" }
    var subrole: String { string("AXSubrole") ?? "" }
    var title: String { string("AXTitle") ?? "" }
    var windowID: CGWindowID { dh_window_id(el) }
    var windows: [AX] { children("AXWindows").filter { $0.role == "AXWindow" } }
    var closeButton: AX? { child("AXCloseButton") }
    var isFullScreen: Bool { bool("AXFullScreen") ?? false }

    static var trusted: Bool { AXIsProcessTrusted() }
    static func askForTrust() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
}

/// A window as the window server lists it.
struct ScreenWindow {
    let id: CGWindowID, pid: pid_t, frame: CGRect, layer: Int, alpha: Double, owner: String, onScreen: Bool

    static func list(_ opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]) -> [ScreenWindow] {
        (CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] ?? []).compactMap(ScreenWindow.init)
    }
    static func one(_ id: CGWindowID) -> ScreenWindow? {
        var ids: UnsafeRawPointer? = UnsafeRawPointer(bitPattern: UInt(id))
        guard let a = CFArrayCreate(nil, &ids, 1, nil),
              let d = CGWindowListCreateDescriptionFromArray(a) as? [[String: Any]] else { return nil }
        return d.first.flatMap(ScreenWindow.init)
    }
    init?(_ d: [String: Any]) {
        guard let n = d[kCGWindowNumber as String] as? CGWindowID, let p = d[kCGWindowOwnerPID as String] as? pid_t,
              let b = d[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
        id = n; pid = p; frame = r
        layer = d[kCGWindowLayer as String] as? Int ?? 0
        alpha = d[kCGWindowAlpha as String] as? Double ?? 1
        onScreen = d[kCGWindowIsOnscreen as String] as? Bool ?? false
        owner = d[kCGWindowOwnerName as String] as? String ?? ""
    }
    /// The normal window under a point, unless something floating (a menu, the Dock) covers it.
    static func at(_ p: CGPoint) -> ScreenWindow? {
        // The Dock and other parts of macOS keep invisible windows as big as the screen above everything: look through those.
        let screens = NSScreen.screens.map(\.frame.size)
        func seeThrough(_ w: ScreenWindow) -> Bool { w.layer != 0 && screens.contains { w.frame.width >= $0.width * 0.95 && w.frame.height >= $0.height * 0.9 } }
        guard let w = list().first(where: { $0.alpha > 0.05 && $0.frame.contains(p) && !seeThrough($0) }) else { return nil }
        return w.layer == 0 ? w : nil
    }
    var ax: AX? {
        let all = AX(pid: pid).windows
        return all.first { $0.windowID == id } ?? all.first { $0.frame == frame }
    }
}

extension NSScreen {
    static var mainHeight: CGFloat { screens.first?.frame.height ?? 0 }
    /// AppKit counts from the bottom left; everything else here counts from the top left.
    static func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height) }
    static func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: mainHeight - p.y) }
    var topLeftFrame: CGRect { NSScreen.flip(frame) }
    var usable: CGRect { NSScreen.flip(visibleFrame) }
    static func containing(_ p: CGPoint) -> NSScreen? { screens.first { $0.topLeftFrame.insetBy(dx: -1, dy: -1).contains(p) } }
    static func holding(_ r: CGRect) -> NSScreen? {
        func area(_ s: NSScreen) -> CGFloat { let i = s.topLeftFrame.intersection(r); return i.isNull ? 0 : i.width * i.height }
        return screens.max { area($0) < area($1) } ?? main
    }
}
