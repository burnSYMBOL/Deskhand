import AppKit
import CPriv

/// What an app took from the battery. Without a name it is the whole Mac: what left the battery in that time, and for how long.
struct Drain: Codable, Equatable {
    var at: Double // seconds since 1970
    var app = "", name = "", path = ""
    var joules = 0.0, full = 0.0, seconds = 0.0 // full: what the battery holds
    var fresh = false // the charger was pulled out just before
    enum CodingKeys: String, CodingKey { case at = "t", app = "i", name = "a", path = "p", joules = "j", full = "f", seconds = "s", fresh = "u" }
}

/// Keeps track of what uses the battery. macOS counts the energy of every program by itself. Deskhand reads those counters when macOS says that the
/// percentage changed or the charger came or went, which takes a millisecond, and notes the difference. Nothing runs in between or while plugged in, and nothing at all unless the user turns this on.
final class BatteryUse {
    static let shared = BatteryUse()
    static let keep = 30.0 * 86400, rest = "rest"
    static var file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Deskhand/battery-use.log")
    private typealias Reading = (at: Date, percent: Int, counts: [pid_t: Count], clock: UInt64)
    typealias Count = (used: UInt64, started: UInt64)
    private let queue = DispatchQueue(label: "battery use", qos: .utility)
    private var on = false, last: Reading?, fresh = false
    private(set) var looks = 0

    /// On the main thread.
    func update() {
        let want = Store.shared.now.batteryUse && Charge.hasBattery; guard want != on else { return }; on = want; PowerNews.shared.update()
        queue.async { if want { self.trim(); self.look() } else { self.last = nil } }
    }
    func changed() { if on { queue.async { self.look() } } }
    func clear() { queue.async { try? FileManager.default.removeItem(at: Self.file); self.last = nil; self.look() } }
    func finish() { queue.sync { if on { look(end: true) } } }

    private func look(end: Bool = false) {
        guard on || end, let i = Charge.Info.read() else { return }
        guard let was = last else { if i.plugged { fresh = true } else { if i.percent > Self.left { fresh = true }; start(i) }; return }
        guard i.percent != was.percent || i.plugged || end else { return } // only the time left has changed
        let now = Self.counts(); looks += 1
        let gone = Double(max(0, was.percent - i.percent)), time = Date().timeIntervalSince(was.at)
        write(Self.drains(was.counts, now, since: was.clock, percent: gone, full: i.full, seconds: time, at: Date(), fresh: fresh, owner: Self.owner))
        fresh = i.plugged; Self.left = i.percent; if i.plugged || end { last = nil } else { last = (at: Date(), percent: i.percent, counts: now, clock: mach_absolute_time()) }
    }
    /// The percentage at the last look, also from before a restart. More than that at the next start means it was charged in between.
    private static var left: Int { get { Store.defaults.object(forKey: "batteryLeft") as? Int ?? 100 } set { Store.defaults.set(newValue, forKey: "batteryLeft") } }
    private func start(_ i: Charge.Info) { Self.left = i.percent; last = (at: Date(), percent: i.percent, counts: Self.counts(), clock: mach_absolute_time()) }

    static func owner(_ pid: pid_t) -> AppRef? { let a = Owner.of(pid, name: "").app; return a.path.isEmpty ? nil : a }
    static func counts() -> [pid_t: Count] {
        var p = [pid_t](repeating: 0, count: 4096); let n = Int(proc_listallpids(&p, Int32(p.count * 4))); var out: [pid_t: Count] = [:]
        for x in p.prefix(max(0, n)) where x > 0 { var u: UInt64 = 0, s: UInt64 = 0; if dh_energy(x, &u, &s) { out[x] = (u, s) } }
        return out
    }
    /// How much each program used between two readings, in joules. One that started in between counts from its start.
    static func between(_ a: [pid_t: Count], _ b: [pid_t: Count], since: UInt64) -> [pid_t: Double] {
        var out: [pid_t: Double] = [:]
        for (pid, n) in b { if let o = a[pid], o.started == n.started { if n.used > o.used { out[pid] = Double(n.used - o.used) / 1e9 } } else if n.started >= since, n.used > 0 { out[pid] = Double(n.used) / 1e9 } }
        return out
    }
    /// The lines for the file: the whole Mac first, then every app that took at least a hundredth of it.
    static func drains(_ a: [pid_t: Count], _ b: [pid_t: Count], since: UInt64, percent: Double, full: Double, seconds: Double, at: Date, fresh: Bool, owner: (pid_t) -> AppRef?) -> [Drain] {
        var apps: [String: Drain] = [:]; let t = at.timeIntervalSince1970.rounded()
        let use = between(a, b, since: since), least = max(0.05, use.values.reduce(0, +) / 1000) // not worth asking for a name
        for (pid, j) in use where j > least { guard let o = owner(pid) else { continue }; apps[o.id, default: Drain(at: t, app: o.id, name: o.name, path: o.path)].joules += j }
        let sum = apps.values.reduce(0) { $0 + $1.joules }, all = max(percent / 100 * full, sum) // whole percents are coarse; the apps can't have used more than everything
        return [Drain(at: t, joules: all, full: full, seconds: seconds, fresh: fresh)] + apps.values.filter { $0.joules >= all / 100 }.sorted { $0.joules > $1.joules }
    }

    // MARK: The file

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = .withoutEscapingSlashes; return e }()
    private static func data(_ l: [Drain]) -> Data { var d = Data(); for x in l { if let j = try? encoder.encode(x) { d.append(j); d.append(10) } }; return d }
    private func write(_ l: [Drain]) {
        guard !l.isEmpty else { return }; let m = FileManager.default
        if !m.fileExists(atPath: Self.file.path) { try? m.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true); m.createFile(atPath: Self.file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        if let h = try? FileHandle(forWritingTo: Self.file) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Self.data(l)); try? h.close() }
    }
    private func trim() {
        let old = Self.load(), new = Self.trimmed(old, now: Date()); guard new.count != old.count else { return }
        try? Self.data(new).write(to: Self.file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }
    /// Forgets after 30 days, and keeps one line per app and hour of what is older than two.
    static func trimmed(_ l: [Drain], now: Date) -> [Drain] {
        let t = now.timeIntervalSince1970; var out: [Drain] = [], place: [String: Int] = [:]
        for d in l where t - d.at < keep {
            guard t - d.at > 2 * 86400 else { out.append(d); continue }
            let k = "\(Int(d.at / 3600)) \(d.app)"
            if let i = place[k] { out[i].joules += d.joules; out[i].seconds += d.seconds; out[i].fresh = out[i].fresh || d.fresh } else { place[k] = out.count; out.append(d) }
        }
        return out
    }
    static func load() -> [Drain] { let d = JSONDecoder(); return ((try? Data(contentsOf: file)) ?? Data()).split(separator: 10).compactMap { try? d.decode(Drain.self, from: Data($0)) } }

    // MARK: For the page

    static let spans: [(String, Double)] = [("Since unplugged", 0), ("Past day", 86400), ("Past 7 days", 7 * 86400), ("Past 30 days", 30 * 86400)]
    struct Share: Identifiable, Equatable { let app: AppRef, percent: Double; var id: String { app.id } }
    /// Percent of a full battery for the whole Mac and each app, and how long the Mac ran on it.
    static func shares(_ all: [Drain], span: Int, now: Date = Date()) -> (total: Double, seconds: Double, apps: [Share]) {
        let from = span == 0 ? all.last { $0.fresh }?.at ?? 0 : now.timeIntervalSince1970 - spans[span].1; var total = 0.0, seconds = 0.0, full = 0.0, apps: [String: (AppRef, Double)] = [:]
        for d in all where d.at >= from {
            if d.app.isEmpty { full = d.full; total += d.full > 0 ? d.joules / d.full * 100 : 0; seconds += d.seconds }
            else if full > 0 { apps[d.app, default: (AppRef(name: d.name, path: d.path, bundleID: d.app == d.path ? "" : d.app), 0)].1 += d.joules / full * 100 }
        }
        return (total, seconds, apps.values.map { Share(app: $0.0, percent: $0.1) }.sorted { $0.percent > $1.percent })
    }
    static func text(_ p: Double) -> String { p < 0.95 ? "under 1%" : "\(Int(p.rounded()))%" }
}
