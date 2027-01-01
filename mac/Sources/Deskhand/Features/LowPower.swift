import AppKit
import CPriv

/// Low Power Mode. Only root may switch it, so Deskhand's small helper does; setting that up asks for the Mac's password once.
enum LowPower {
    static var on: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    private static let queue = DispatchQueue(label: "low power")
    private(set) static var busy = false, trouble: String?

    /// From the menu or the page.
    static func set(_ want: Bool) {
        let i = Charge.Info.read(); mine = false; if !want, let i, !i.plugged, i.percent <= Store.shared.p.lowAt { told = true } // turned off by hand: left alone until the next charge
        ask(want, i?.plugged ?? true) { _ in }
    }
    /// Sees to it that the helper is there before it is needed.
    static func ready() { ask(on, Charge.Info.read()?.plugged ?? true) { ok in if ok { news() } else { Store.shared.p.lowOn = false } } }
    private static func ask(_ want: Bool, _ plugged: Bool, done: @escaping (Bool) -> Void) {
        guard !busy else { return }; busy = true; trouble = nil; Side.shared.tell()
        queue.async {
            var r = dh_low(want, plugged), no: String?
            if r < 0 { no = Charge.setUpQuietly(); if no == nil { DispatchQueue.main.async { Charge.update() }; r = dh_low(want, plugged) } } // the first time
            if no == nil, r != 1 { no = "macOS didn't change Low Power Mode." }
            DispatchQueue.main.async { busy = false; trouble = no == Admin.refused ? nil : no; Side.shared.tell(); if let t = trouble { Notes.shared.show(.init(id: "low", symbol: "leaf", title: "Low Power Mode", text: t)) }; done(no == nil) }
        }
    }

    // MARK: By itself at a percentage

    /// Whether Deskhand turned it on by itself, and whether that happened already on this charge. Both are kept: Deskhand may be closed in between.
    private static var mine: Bool { get { Store.defaults.bool(forKey: "lowMine") } set { if newValue != mine { Store.defaults.set(newValue, forKey: "lowMine") } } }
    private static var told: Bool { get { Store.defaults.bool(forKey: "lowTold") } set { if newValue != told { Store.defaults.set(newValue, forKey: "lowTold") } } }
    struct State: Equatable { var mine = false, told = false }
    enum Step { case none, on, off }
    /// What to do now. It goes on once per charge, so someone who turns it off again is left in peace, and off again with the charger if it was turned on here.
    static func next(_ s: State, wanted: Bool, at: Int, percent: Int, plugged: Bool, low: Bool) -> (State, Step) {
        if s.mine, plugged || !wanted || percent > at { return (State(), .off) } // also when it isn't on now: the charger has a setting of its own
        if plugged || percent > at || !wanted { return (State(), .none) }
        if s.told { return (s, .none) }
        return low ? (State(mine: false, told: true), .none) : (State(mine: true, told: true), .on)
    }
    /// macOS said that something about the battery changed, or the settings did.
    static func news() {
        let p = Store.shared.now; guard p.lowOn || mine || told, let i = Charge.Info.read() else { return }
        let (s, step) = next(State(mine: mine, told: told), wanted: p.lowOn, at: p.lowAt, percent: i.percent, plugged: i.plugged, low: on)
        mine = s.mine; told = s.told; guard step != .none else { return }
        queue.async { if dh_low(step == .on, false) != 1 { DispatchQueue.main.async { mine = false; trouble = "The helper for Low Power Mode didn't answer. Turn the switch off and on again."; Side.shared.tell() } } }
    }
}
