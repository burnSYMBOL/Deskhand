import CPriv
import Foundation
import IOKit
import IOKit.ps

/// Stops charging at a percentage. From 80 up macOS does it by itself. Below that a small helper works the switch in the battery chip.
enum Charge {
    enum Way { case macOS, helper, none }
    static func way(_ percent: Int, mac: Bool = dh_limit_supported(), chip: Bool = dh_charge_switch() != 0) -> Way { percent >= 100 ? .macOS : percent >= 80 && mac ? .macOS : chip ? .helper : .none }
    static let helper = "/Library/PrivilegedHelperTools/com.deskhand.power", plist = "/Library/LaunchDaemons/com.deskhand.power.plist"
    static var hasHelper: Bool { FileManager.default.fileExists(atPath: plist) && FileManager.default.fileExists(atPath: helper) }
    static var hasBattery: Bool { Info.read() != nil }
    private static let queue = DispatchQueue(label: "charge")
    /// Whether the limit macOS has now was set here. One the user made in System Settings is never taken away.
    private static var mine: Bool { get { Store.defaults.bool(forKey: "limitMine") } set { Store.defaults.set(newValue, forKey: "limitMine") } }

    /// Does what the settings say. Tells the window when that didn't work.
    static func update() { let p = Store.shared.now; queue.async { let t = apply(p.limitOn ? p.limit : 100); DispatchQueue.main.async { if trouble != t { trouble = t; Side.shared.tell() } } } }
    static private(set) var trouble: String?
    private static func apply(_ percent: Int) -> String? {
        let w = way(percent)
        if w != .helper, hasHelper, percent < 100 || helperOn { if dh_power(100, 0) != 1 { return "The helper that limits charging didn't answer." }; helperOn = false }
        if w != .macOS || percent >= 100, mine { if dh_limit_off() { mine = false } }
        switch w {
        case .macOS:
            guard percent < 100 else { return nil }
            if dh_limit_get() == percent { return nil }
            guard dh_limit_set(Int32(percent)) else { return "macOS didn't accept the limit." }
            mine = true; return nil
        case .helper:
            if dh_limit_supported(), dh_limit_get() < 100 { _ = dh_limit_off() } // two limits at once would argue
            switch dh_power(Int32(percent), 0) { case 1: helperOn = true; return nil; case 0: return "The battery didn't accept the limit."; default: return hasHelper ? "The helper that limits charging didn't answer." : nil } // the page offers to set it up
        case .none: return "This Mac only allows limits from 80 percent."
        }
    }
    private static var helperOn: Bool { get { Store.defaults.bool(forKey: "limitHelper") } set { Store.defaults.set(newValue, forKey: "limitHelper") } }
    /// Full this one time, for example before a trip.
    static func once() { let p = Store.shared.now; queue.async { _ = way(p.limit) == .helper ? dh_power(Int32(p.limit), 1) == 1 : dh_limit_once() } }

    // MARK: The helper, set up from the window because macOS asks for the password there

    static func setUp() -> String? {
        let src = Bundle.main.bundlePath + "/Contents/Helpers/deskhand-power"
        let job: [String: Any] = ["Label": "com.deskhand.power", "Program": helper, "ProgramArguments": [helper], "RunAtLoad": true, "MachServices": ["com.deskhand.power": true], "ProcessType": "Interactive", "AssociatedBundleIdentifiers": ["com.deskhand.Deskhand"]]
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("com.deskhand.power.plist").path
        guard FileManager.default.fileExists(atPath: src), (job as NSDictionary).write(toFile: tmp, atomically: true) else { return "The helper is missing from this copy of Deskhand." }
        return Admin.run(["/bin/launchctl bootout system/com.deskhand.power 2>/dev/null", "/bin/mkdir -p /Library/PrivilegedHelperTools",
                          "/usr/bin/install -o root -g wheel -m 755 \(Admin.quote(src)) \(helper) && /usr/bin/install -o root -g wheel -m 644 \(Admin.quote(tmp)) \(plist) && /bin/launchctl enable system/com.deskhand.power && /bin/launchctl bootstrap system \(plist)"],
                         why: "Deskhand wants to set up the helper that stops charging below 80 percent.")
    }
    static func remove() -> String? {
        Admin.run(["/bin/launchctl bootout system/com.deskhand.power 2>/dev/null", "/bin/rm -f \(helper) \(plist) \(Admin.quote("/Library/Application Support/Deskhand/charge-limit"))"], why: "Deskhand wants to remove the helper that limits charging.")
    }

    /// What the battery says about itself.
    struct Info: Equatable {
        enum Sign { case none, charging, plugged }
        var sign: Sign { charging ? .charging : plugged ? .plugged : .none }
        func words(limit: Int) -> String { charging ? "Charging" : !plugged ? "On battery" : percent >= 100 ? "Full" : limit < 100 && percent >= limit - 5 ? "Plugged in, held at the limit" : "Plugged in, not charging" }
        var percent = 0, plugged = false, charging = false, cycles = 0, health = 0, heat = 0.0, watts = 0.0, full = 0.0 // full: joules in a full battery
        static func read() -> Info? {
            let s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSmartBattery")); guard s != 0 else { return nil }; defer { IOObjectRelease(s) }
            func v(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() }
            func n(_ k: String) -> Int { (v(k) as? NSNumber)?.intValue ?? 0 }
            guard v("BatteryInstalled") as? Bool != false, let c = v("CurrentCapacity") as? Int else { return nil }
            let design = n("DesignCapacity"), full = n("NominalChargeCapacity") > 0 ? n("NominalChargeCapacity") : n("AppleRawMaxCapacity")
            return Info(percent: c, plugged: v("ExternalConnected") as? Bool ?? false, charging: v("IsCharging") as? Bool ?? false, cycles: n("CycleCount"),
                        health: design > 0 ? min(100, Int((Double(full) / Double(design) * 100).rounded())) : 0, heat: Double(n("Temperature")) / 100, watts: Double(Int64(truncatingIfNeeded: (v("InstantAmperage") as? NSNumber)?.int64Value ?? 0)) * Double(n("Voltage")) / 1e6, full: Double(full) / 1000 * 11.55 * 3600) // three cells of 3.85 volts
        }
    }
}

/// Runs a few fixed commands as administrator. macOS shows its own password window; Deskhand never sees the password.
enum Admin {
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static let refused = "Nothing was changed, because the password wasn't given."
    static func script(_ commands: [String], why: String) -> String {
        func text(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return "do shell script \(text(commands.joined(separator: "; "))) with prompt \(text(why)) with administrator privileges"
    }
    /// Nil when it worked. Call it on the main thread.
    static func run(_ commands: [String], why: String) -> String? {
        var e: NSDictionary?
        NSAppleScript(source: script(commands, why: why))?.executeAndReturnError(&e)
        guard let e else { return nil }
        return (e[NSAppleScript.errorNumber] as? Int) == -128 ? refused : "That didn't work: \(e[NSAppleScript.errorMessage] as? String ?? "unknown error")"
    }
}
