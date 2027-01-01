import AppKit
import Carbon

/// A key with the keys held down beside it. A code below zero means the shortcut was cleared.
struct Combo: Codable, Equatable {
    var code: Int, mods: Int
    static let cleared = Combo(code: -1, mods: 0)
    var empty: Bool { code < 0 }

    static let order: [(mask: Int, sign: String, name: String)] = [(controlKey, "⌃", "Control"), (optionKey, "⌥", "Option"), (shiftKey, "⇧", "Shift"), (cmdKey, "⌘", "Command")]
    static func signs(_ m: Int) -> String { order.filter { m & $0.mask != 0 }.map(\.sign).joined() }
    static func mods(_ f: NSEvent.ModifierFlags) -> Int { (f.contains(.control) ? controlKey : 0) | (f.contains(.option) ? optionKey : 0) | (f.contains(.shift) ? shiftKey : 0) | (f.contains(.command) ? cmdKey : 0) }

    static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    private static let named: [Int: String] = [kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "esc", kVK_Tab: "⇥", kVK_Space: "Space", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_Help: "Help"]
    var key: String {
        if let n = Self.named[code] { return n }
        if let i = Self.functionKeys.firstIndex(of: code) { return "F\(i + 1)" }
        // What the key types on this keyboard, so a French or German one shows its own letters.
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, c = [UniChar](repeating: 0, count: 4)
        let r = data.withUnsafeBytes { UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &c) }
        let s = String(utf16CodeUnits: c, count: n).uppercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return r == noErr && !s.isEmpty ? s : "Key \(code)"
    }
    var label: String { empty ? "" : Self.signs(mods) + key }
}

/// A key that changes what a click does while it is held.
enum HeldKey: String, Codable, CaseIterable, Identifiable {
    case control, option, shift, command
    var id: String { rawValue }
    var label: String { switch self { case .control: "⌃ Control"; case .option: "⌥ Option"; case .shift: "⇧ Shift"; case .command: "⌘ Command" } }
    func held(_ f: CGEventFlags) -> Bool { f.contains(self == .control ? .maskControl : self == .option ? .maskAlternate : self == .shift ? .maskShift : .maskCommand) }
}

/// Keyboard shortcuts that work in every app.
final class HotKeys: ObservableObject {
    static let shared = HotKeys()
    /// The keys Deskhand comes with. `extra` ones hold down one more key.
    struct Key { let spot: Spot; let code: Int; var extra = false }
    static let all: [Key] = [
        .init(spot: .full, code: kVK_Return), .init(spot: .almost, code: kVK_ANSI_A), .init(spot: .left, code: kVK_LeftArrow), .init(spot: .right, code: kVK_RightArrow),
        .init(spot: .top, code: kVK_UpArrow), .init(spot: .bottom, code: kVK_DownArrow), .init(spot: .topLeft, code: kVK_ANSI_U), .init(spot: .topRight, code: kVK_ANSI_I),
        .init(spot: .bottomLeft, code: kVK_ANSI_J), .init(spot: .bottomRight, code: kVK_ANSI_K), .init(spot: .leftThird, code: kVK_ANSI_D), .init(spot: .middleThird, code: kVK_ANSI_F),
        .init(spot: .rightThird, code: kVK_ANSI_G), .init(spot: .leftTwoThirds, code: kVK_ANSI_E), .init(spot: .rightTwoThirds, code: kVK_ANSI_T), .init(spot: .center, code: kVK_ANSI_C),
        .init(spot: .pair, code: kVK_ANSI_S), .init(spot: .restore, code: kVK_Delete), .init(spot: .nextScreen, code: kVK_RightArrow, extra: true), .init(spot: .minimize, code: -1),
    ]
    static let firstLead = controlKey | optionKey

    /// The keys an action has now: the user's own, or the ones it came with. Nil when it has none.
    static func combo(_ s: Spot, _ p: Prefs) -> Combo? { combo(s.rawValue, p) }
    static func combo(_ o: String, _ p: Prefs) -> Combo? {
        if let c = p.keys[o] { return c.empty ? nil : c }
        guard let s = Spot(rawValue: o), let k = all.first(where: { $0.spot == s }), k.code >= 0 else { return nil }
        let more = k.extra ? [cmdKey, shiftKey, optionKey, controlKey].first { p.lead & $0 == 0 } ?? 0 : 0
        return Combo(code: k.code, mods: p.lead | more)
    }
    static func label(_ s: Spot) -> String? { combo(s, Store.shared.now)?.label }
    /// Another action with the same keys.
    static func twin(_ o: String, _ c: Combo, _ p: Prefs) -> String? { owners(p).first { $0 != o && combo($0, p) == c } }
    /// Everything that can have keys: the places for windows, the user's layouts, the extra bright screen and the night light.
    static func owners(_ p: Prefs) -> [String] { all.map(\.spot.rawValue) + p.layouts.map(\.key) + [bright, night] }
    static let bright = "bright", night = "night", anywhere = [bright, night] // these work without the Accessibility permission, too
    /// Whether the action is one of the places for windows.
    static func isSpot(_ o: String) -> Bool { Spot(rawValue: o) != nil }
    static func name(_ o: String, _ p: Prefs) -> String { o == bright ? "Extra bright" : o == night ? "Night light" : Spot(rawValue: o)?.label ?? p.layouts.first { $0.key == o }?.name ?? "" }
    static func act(_ o: String) { if o == bright { if Bright.possible { Store.shared.p.brightOn.toggle() } } else if o == night { Store.shared.p.nightOn.toggle() } else if let s = Spot(rawValue: o) { Snapper.shared.act(s) } else { Layouts.shared.put(String(o.dropFirst(Layout.prefix.count))) } }
    /// The keys that start every shortcut: two or three, and not only Shift.
    static func goodLead(_ m: Int) -> Bool { (2...3).contains(Combo.order.filter { m & $0.mask != 0 }.count) }

    /// Why keys can't be used, in words for the user. Nil when they are fine.
    static func problem(_ c: Combo, system: [Combo] = systemKeys()) -> String? {
        let f = Combo.functionKeys.contains(c.code)
        if !f, c.mods & (controlKey | optionKey | cmdKey) == 0 { return "\(c.label) alone would get in the way of typing. Hold ⌃, ⌥ or ⌘ too." }
        if !f, c.mods == cmdKey { return "Apps use \(c.label) themselves. Hold ⌃, ⌥ or ⇧ too." }
        if system.contains(c) { return "macOS uses \(c.label) itself. You can change that in System Settings, under Keyboard." }
        return nil
    }
    /// Shortcuts macOS has switched on for itself, like Spotlight and screenshots.
    static func systemKeys() -> [Combo] {
        var a: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&a) == noErr, let list = a?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard d[kHISymbolicHotKeyEnabled as String] as? Bool == true, let c = d[kHISymbolicHotKeyCode as String] as? Int, let m = d[kHISymbolicHotKeyModifiers as String] as? Int, c != 0xFFFF else { return nil }
            return Combo(code: c, mods: m & (controlKey | optionKey | shiftKey | cmdKey))
        }
    }

    private var refs: [EventHotKeyRef] = []
    private var installed = false, owners: [String] = []
    /// For checks: hears the shortcut in place of moving a window.
    var heard: ((String) -> Void)?
    private(set) var away = false
    static var inSkipped: Bool { NSWorkspace.shared.frontmostApplication.map { Snapper.skips($0.processIdentifier) } ?? false }
    /// Shortcuts macOS would not hand over, because something else has them.
    @Published private(set) var taken: [String] = []
    /// Off while new keys are being chosen, so pressing them doesn't move a window.
    var paused = false { didSet { if paused != oldValue { if Role.window { WindowSide.shared.send(.paused(paused)) } else { update() } } } }
    func heardTaken(_ t: [String]) { if t != taken { taken = t } }

    private var watcher: Any?
    func update() {
        // An app that is left alone gets its keys back while it is in front.
        if watcher == nil { watcher = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in if let s = self, s.away != Self.inSkipped { s.update() } } }
        away = Self.inSkipped
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; var no: [String] = []
        defer { if taken != no { taken = no; Side.shared.tell() } }
        let p = Store.shared.now
        let windows = p.snapOn && p.hotkeysOn && AX.trusted && !away; guard !paused, windows || Self.anywhere.contains(where: { Self.combo($0, p) != nil }) else { return }
        if !installed {
            installed = true
            var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, e, _ in
                var id = EventHotKeyID()
                GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let now = HotKeys.shared.owners; if now.indices.contains(Int(id.id)) { let o = now[Int(id.id)]; if let h = HotKeys.shared.heard { h(o) } else { HotKeys.act(o) } }
                return noErr
            }, 1, &t, nil, nil)
        }
        owners = Self.owners(p)
        for (i, o) in owners.enumerated() {
            guard windows || Self.anywhere.contains(o), let c = Self.combo(o, p) else { continue }
            var ref: EventHotKeyRef?
            let r = RegisterEventHotKey(UInt32(c.code), UInt32(c.mods), EventHotKeyID(signature: 0x4448_4E44, id: UInt32(i)), GetEventDispatcherTarget(), 0, &ref)
            if r == noErr, let ref { refs.append(ref) } else { no.append(o) }
        }
    }
}

/// Listens for the new keys of one action.
final class KeyRecorder: ObservableObject {
    static let shared = KeyRecorder()
    @Published private(set) var owner: String?
    @Published private(set) var held = ""
    @Published private(set) var trouble: String?
    /// The keys belong to another action: offer to move them here.
    @Published private(set) var swap: (to: String, from: String, combo: Combo)?
    private var monitor: Any?

    func start(_ o: String) {
        stop(); trouble = nil; swap = nil; owner = o; HotKeys.shared.paused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            if e.type == .flagsChanged { self?.held = Combo.signs(Combo.mods(e.modifierFlags)) } else if !e.isARepeat { self?.press(Combo(code: Int(e.keyCode), mods: Combo.mods(e.modifierFlags))) }
            return nil
        }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; held = ""
        if owner != nil { owner = nil; HotKeys.shared.paused = false }
    }
    func press(_ c: Combo) {
        guard let o = owner else { return }
        if c.mods == 0, c.code == kVK_Escape { trouble = nil; stop(); return }
        if c.mods == 0, c.code == kVK_Delete || c.code == kVK_ForwardDelete { trouble = nil; Store.shared.p.keys[o] = Combo.cleared; stop(); return }
        if let p = HotKeys.problem(c) { trouble = p; return } // keeps listening
        trouble = nil
        if let other = HotKeys.twin(o, c, Store.shared.p) { stop(); swap = (o, other, c); return }
        Store.shared.p.keys[o] = c; stop()
    }
    func takeOver() { if let x = swap { swap = nil; var p = Store.shared.p; p.keys[x.from] = Combo.cleared; p.keys[x.to] = x.combo; Store.shared.p = p } }
    func leave() { stop(); trouble = nil; swap = nil }
}
