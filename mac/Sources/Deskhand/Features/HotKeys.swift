import AppKit
import Carbon

/// Keyboard shortcuts that work in every app.
final class HotKeys {
    static let shared = HotKeys()
    struct Key { let spot: Spot; let code: Int; let label: String; var command = false }
    static let all: [Key] = [
        .init(spot: .full, code: kVK_Return, label: "↩"), .init(spot: .almost, code: kVK_ANSI_A, label: "A"),
        .init(spot: .left, code: kVK_LeftArrow, label: "←"), .init(spot: .right, code: kVK_RightArrow, label: "→"),
        .init(spot: .top, code: kVK_UpArrow, label: "↑"), .init(spot: .bottom, code: kVK_DownArrow, label: "↓"),
        .init(spot: .topLeft, code: kVK_ANSI_U, label: "U"), .init(spot: .topRight, code: kVK_ANSI_I, label: "I"),
        .init(spot: .bottomLeft, code: kVK_ANSI_J, label: "J"), .init(spot: .bottomRight, code: kVK_ANSI_K, label: "K"),
        .init(spot: .leftThird, code: kVK_ANSI_D, label: "D"), .init(spot: .middleThird, code: kVK_ANSI_F, label: "F"),
        .init(spot: .rightThird, code: kVK_ANSI_G, label: "G"),
        .init(spot: .leftTwoThirds, code: kVK_ANSI_E, label: "E"), .init(spot: .rightTwoThirds, code: kVK_ANSI_T, label: "T"),
        .init(spot: .center, code: kVK_ANSI_C, label: "C"), .init(spot: .restore, code: kVK_Delete, label: "⌫"),
        .init(spot: .pair, code: kVK_ANSI_S, label: "S"),
        .init(spot: .nextScreen, code: kVK_RightArrow, label: "→", command: true),
    ]
    static func label(_ s: Spot) -> String? { all.first { $0.spot == s }.map { "⌃⌥" + ($0.command ? "⌘" : "") + $0.label } }

    private var refs: [EventHotKeyRef] = []
    private var installed = false
    /// Shortcuts another app already owns.
    private(set) var taken: [Spot] = []

    func update() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; taken = []
        let p = Store.shared.now
        guard p.snapOn, p.hotkeysOn, AX.trusted else { return }
        if !installed {
            installed = true
            var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, e, _ in
                var id = EventHotKeyID()
                GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                if HotKeys.all.indices.contains(Int(id.id)) { Snapper.shared.act(HotKeys.all[Int(id.id)].spot) }
                return noErr
            }, 1, &t, nil, nil)
        }
        for (i, k) in Self.all.enumerated() {
            var ref: EventHotKeyRef?
            let mods = controlKey | optionKey | (k.command ? cmdKey : 0)
            let r = RegisterEventHotKey(UInt32(k.code), UInt32(mods), EventHotKeyID(signature: 0x4448_4E44, id: UInt32(i)), GetEventDispatcherTarget(), 0, &ref)
            if r == noErr, let ref { refs.append(ref) } else { taken.append(k.spot) }
        }
    }
}
