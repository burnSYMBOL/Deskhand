import Foundation

/// Tells when an app suddenly takes far more of the battery than it usually does. It looks at what BatteryUse just wrote down, so it never measures anything itself.
enum Hog {
    struct Find: Equatable { let app: AppRef; let now: Double, usual: Double? } // percent of a full battery in an hour
    static let least = 8.0, leastNew = 15.0, times = 3.0
    /// The last quarter of an hour or more on battery, against the time before.
    static func find(_ all: [Drain], now: Date) -> Find? {
        let t = now.timeIntervalSince1970; var from = t, seconds = 0.0
        for d in all.reversed() where d.app.isEmpty { if t - d.at > 3600 || seconds >= 900 { break }; seconds += d.seconds; from = d.at }
        guard seconds >= 600 else { return nil }
        let recent = BatteryUse.shares(all.filter { $0.at >= from }, span: 1, now: now).apps.filter { $0.part == nil }, old = all.filter { $0.at < from }, hours = old.filter(\.app.isEmpty).reduce(0) { $0 + $1.seconds } / 3600
        for a in recent { // the most first
            let rate = a.percent / (seconds / 3600); guard rate >= least else { return nil }
            let mine = old.filter { $0.app == a.app.id }; guard hours >= 2, !mine.isEmpty else { if rate >= leastNew { return Find(app: a.app, now: rate, usual: nil) }; continue }
            // What it usually takes counts only the stretches it was used in, or an app that is rarely open would always be news.
            let when = Set(mine.map(\.at)), span = old.filter { $0.app.isEmpty && when.contains($0.at) }.reduce(0) { $0 + $1.seconds } / 3600, used = BatteryUse.shares(old.filter { when.contains($0.at) }, span: 3, now: now).apps.first { $0.app.id == a.app.id }?.percent ?? 0
            let usual = span > 0 ? used / span : 0; if rate >= usual * times { return Find(app: a.app, now: rate, usual: usual) }
        }
        return nil
    }
    private static var told: [String: Date] = [:]
    /// On BatteryUse's own queue, right after it wrote.
    static func look() {
        guard Store.shared.now.hogOn, let f = find(BatteryUse.load(), now: Date()), told[f.app.id].map({ -$0.timeIntervalSinceNow > 4 * 3600 }) ?? true else { return }; told[f.app.id] = Date()
        DispatchQueue.main.async { Notes.shared.show(note(f), for: 20) }
    }
    static func note(_ f: Find) -> Notes.Note {
        .init(id: "hog", path: f.app.path, title: "\(f.app.name) is using a lot of battery", text: "About \(BatteryUse.text(f.now)) an hour" + (f.usual.map { $0 >= 0.1 ? ". Usually it is \(BatteryUse.text($0).replacingOccurrences(of: ".0%", with: "%"))" : ". Usually it is next to nothing" } ?? ""), button: "Show") { AppDelegate.shared.showWindow(.battery) }
    }
}
