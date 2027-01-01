import AppKit
import UniformTypeIdentifiers

/// Every setting in one file, to keep safe or to take to another Mac.
struct Backup: Codable {
    var app = "Deskhand", system = "Mac", version = "", login = false
    var settings: Prefs

    enum Problem: LocalizedError {
        case notOurs, windows, damaged
        var errorDescription: String? {
            switch self {
            case .notOurs: "That file doesn't hold Deskhand settings."
            case .windows: "Those settings are from Deskhand for Windows. Its lists point to Windows programs, so they can't be used on a Mac."
            case .damaged: "That file is damaged, so nothing was changed."
            }
        }
    }
    static func write(_ p: Prefs, login: Bool, version: String) throws -> Data {
        var p = p; p.passes = []; p.askKnown = [] // those belong to this moment and this Mac
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(Backup(version: version, login: login, settings: p))
    }
    static func read(_ d: Data) throws -> (settings: Prefs, login: Bool) {
        guard d.count < 5_000_000, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["app"] as? String == "Deskhand" else { throw Problem.notOurs }
        if o["system"] as? String == "Windows" { throw Problem.windows }
        guard let s = o["settings"] as? [String: Any], let raw = try? JSONSerialization.data(withJSONObject: s), let p = Store.read(raw) else { throw Problem.damaged }
        return (tidy(p), o["login"] as? Bool ?? false)
    }
    /// Someone may have edited the file, so nothing in it may leave Deskhand unusable.
    static func tidy(_ p: Prefs) -> Prefs {
        var p = p
        p.gap = min(max(p.gap, 0), 24); p.pointerSpeed = min(max(p.pointerSpeed, 0.25), 4); p.limit = min(max(p.limit, 20), 100); p.lowAt = min(max(p.lowAt, 5), 95); p.nightStrong = min(max(p.nightStrong, 0.05), 1); p.nightColor = min(max(p.nightColor, 0), 1); p.nightFrom = min(max(p.nightFrom, 0), 1439); p.nightTo = min(max(p.nightTo, 0), 1439); p.volumes = p.volumes.map { AppVolume(app: $0.app, level: min(max($0.level, 0), 1)) }; p.brightLevel = min(max(p.brightLevel, Bright.least), Bright.most); p.awakeMinutes = min(max(p.awakeMinutes, 0), 1440); p.passes = []; p.askKnown = []; p.welcomed = true; p.importsOffered = true
        if !HotKeys.goodLead(p.lead) { p.lead = HotKeys.firstLead }
        if RGB(p.accent) == nil { p.accent = Accent.first }
        p.layouts = p.layouts.filter { l in l.places.allSatisfy { p in [p.part.minX, p.part.minY, p.part.width, p.part.height].allSatisfy { $0.isFinite && abs($0) < 50 } } }
        var homes = Set<String>(); p.homes = p.homes.filter { Home.spots.contains($0.spot) && homes.insert($0.id).inserted }
        var seen = Set<String>(); p.barButtons = p.barButtons.filter { seen.insert($0.id).inserted }
        for b in BarButton.builtIn where !seen.contains(b.id) { p.barButtons.append(b) }
        return p
    }

    static func save() {
        let s = NSSavePanel(); s.nameFieldStringValue = "Deskhand settings.json"; s.allowedContentTypes = [.json]
        guard s.runModal() == .OK, let u = s.url else { return }
        do { try write(Store.shared.p, login: Live.shared.login, version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "").write(to: u, options: .atomic) } catch { say("The settings could not be saved.", error) }
    }
    /// Returns the settings from before, so that this can be undone.
    static func restore() -> (Prefs, Bool)? {
        let o = NSOpenPanel(); o.allowedContentTypes = [.json]
        guard o.runModal() == .OK, let u = o.url else { return nil }
        do {
            let new = try read(try Data(contentsOf: u)), was = (Store.shared.p, Live.shared.login)
            put(new.settings, new.login); return was
        } catch { say("The settings could not be restored.", error); return nil }
    }
    static func put(_ p: Prefs, _ login: Bool) { var p = p; if p.askOn, p.askKnown.isEmpty { p.askKnown = Newcomer.present() }; Store.shared.p = p; if login != Live.shared.login { Live.shared.setLogin(login) } }
    private static func say(_ t: String, _ e: Error) { let a = NSAlert(); a.messageText = t; a.informativeText = e.localizedDescription; a.runModal() }
}
