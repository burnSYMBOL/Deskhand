import CPriv
import Foundation

/// macOS says when the battery's percentage changes or the charger comes or goes. One ear for everything in Deskhand that wants to know,
/// and none at all when nothing does. News about the time left comes far more often, so it is only taken while charging, where it also tells that charging stopped.
final class PowerNews {
    static let shared = PowerNews()
    private var tokens: [String: Int32] = [:]
    /// On the main thread.
    func update() {
        let p = Store.shared.now, icon = BatteryIcon.shared.info, want = icon != nil || Charge.full.on || (p.batteryUse || p.lowOn) && Charge.hasBattery
        var l: [String] = want ? ["percent", "source"] : []
        let bright = p.brightOn && !p.brightBattery && Charge.hasBattery; if bright, !want { l.append("source") }
        if let icon { l.append("lowbattery"); if icon.plugged { l.append("timeremaining") } }
        for (n, t) in tokens where !l.contains(n) { notify_cancel(t); tokens[n] = nil }
        for n in l where tokens[n] == nil {
            var t: Int32 = 0
            if notify_register_dispatch("com.apple.system.powersources.\(n)", &t, .main, { [weak self] _ in
                BatteryIcon.shared.look(); if n == "percent" || n == "source" { BatteryUse.shared.changed(); Charge.news(); LowPower.news() }; if n == "source", Store.shared.now.brightOn { Bright.shared.update() }; self?.update()
            }) == NOTIFY_STATUS_OK { tokens[n] = t }
        }
    }
    var listening: [String] { tokens.keys.sorted() }
}
