import AppKit
import CPriv

/// What an app took from the battery. Without a name it is the whole Mac: what left the battery in that time, and for how long.
struct Drain: Codable, Equatable {
    var at: Double // seconds since 1970
    var app = "", name = "", path = ""
    var joules = 0.0, full = 0.0, seconds = 0.0 // full: what the battery holds
    var fresh = false // the charger was pulled out just before
    var real: Double? // joules the Mac really used in that time. The percentage moves in jumps, so it only tells how much is gone, not when
    enum CodingKeys: String, CodingKey { case at = "t", app = "i", name = "a", path = "p", joules = "j", full = "f", seconds = "s", fresh = "u", real = "w" }
}

/// Where the battery went when it wasn't an app. The names are also in the file.
enum Part: String, CaseIterable {
    case screen, macos, memory, small, asleep, other, old
    static let prefix = "part:"
    var id: String { Self.prefix + rawValue }
    var title: String {
        switch self {
        case .screen: "Screen"; case .macos: "macOS"; case .memory: "Memory"; case .small: "Small programs"; case .asleep: "While asleep"
        case .other: "Wi-Fi, storage and other parts"; case .old: "Before this was split up"
        }
    }
    var symbol: String { switch self { case .screen: "sun.max"; case .macos: "apple.logo"; case .memory: "memorychip"; case .small: "square.grid.2x2"; case .asleep: "moon.zzz"; case .other: "wifi"; case .old: "clock" } }
    var help: String {
        switch self {
        case .screen: "The light of the built-in screen, from the Mac's own meter. Lower the brightness to save here"
        case .macos: "The programs that belong to macOS, and its core"
        case .memory: "The memory and its wiring. It works for every app, and macOS doesn't tell for which"
        case .small: "Programs that each used very little"
        case .asleep: "What the battery lost while the Mac slept"
        case .other: "Wi-Fi, Bluetooth, storage, speakers, things that are plugged in, and what is lost on the way from the battery. The Mac has no separate meters for these"
        case .old: "Recorded by an older version, which couldn't tell these apart: the screen, macOS, memory and programs that had ended"
        }
    }
    /// What some of macOS' programs are for.
    static func plain(_ n: String) -> String {
        switch n {
        case "WindowServer": "drawing the screen"; case "MTLCompilerService": "preparing graphics"; case "mds", "mds_stores", "mdworker", "mdworker_shared", "mdbulkimport", "corespotlightd", "spotlightknowledged": "Spotlight"; case "coreaudiod": "sound"; case "backupd": "Time Machine"
        case "photoanalysisd", "photolibraryd", "mediaanalysisd": "Photos"; case "cloudd", "bird", "fileproviderd": "iCloud"; case "bluetoothd": "Bluetooth"; case "softwareupdated", "mobileassetd": "updates"
        case "XProtect", "XprotectService", "syspolicyd", "trustd": "security checks"; case "loginwindow": "the login window"; default: n
        }
    }
}

/// Keeps track of what uses the battery. macOS counts the energy of every app and of its own programs by itself, and the chip and the screen have meters. Deskhand reads those when macOS says
/// that the percentage changed, the charger came or went, or the Mac or its screen goes to sleep, which takes a few milliseconds, and notes the difference. Nothing runs in between or while plugged in, and nothing at all unless the user turns this on.
final class BatteryUse {
    static let shared = BatteryUse()
    static let keep = 30.0 * 86400
    static var file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Deskhand/battery-use.log")
    /// An app with everything it started.
    struct Count { var processor = 0.0, graphics = 0.0, alive = 0.0, pids: [pid_t] = []; var used: Double { processor + graphics } }
    struct Chip { var processor = 0.0, graphics = 0.0, memory = 0.0, known = false }
    /// What was measured between two readings that doesn't belong to an app, in joules.
    struct Rest { var processor = 0.0, graphics = 0.0, memory = 0.0, screen = 0.0, asleep = 0.0 }
    private typealias Reading = (at: Date, percent: Int, counts: [UInt64: Count], chip: Chip, load: Load)
    private let queue = DispatchQueue(label: "battery use", qos: .utility)
    private var on = false, last: Reading?, fresh = false, tokens: [Any] = []
    private let light = Light(); private var slept = 0.0, before: Double?

    /// The light of the screen. Its meter only tells the power at this moment, so it is read whenever something else is, and the time in between counts with the average.
    final class Light {
        private(set) var joules = 0.0; private var watts = 0.0, at: UInt64 = 0
        func start() { joules = 0; watts = max(0, dh_watts("PDBR")); at = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
        func mark(off: Bool = false) { let t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), w = off ? 0 : max(0, dh_watts("PDBR")); joules += Self.between(watts, w, seconds: Double(t - at) / 1e9, off: off); watts = w; at = t }
        /// Before the screen goes off it had its old light until the end, and one that has just come on had none yet when it was read.
        static func between(_ a: Double, _ b: Double, seconds: Double, off: Bool) -> Double { (off ? a : a < 0.05 ? b : (a + b) / 2) * seconds }
    }

    /// On the main thread.
    func update() {
        let want = Store.shared.now.batteryUse && Charge.hasBattery; guard want != on else { return }; on = want; PowerNews.shared.update()
        let c = NSWorkspace.shared.notificationCenter; tokens.forEach(c.removeObserver); tokens = []
        if want {
            func hear(_ n: Notification.Name, _ f: @escaping (BatteryUse) -> Void) { tokens.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in guard let self else { return }; self.queue.async { if self.last != nil { f(self) } } }) }
            hear(NSWorkspace.screensDidSleepNotification) { $0.light.mark(off: true) }; hear(NSWorkspace.screensDidWakeNotification) { $0.light.mark(off: true) }
            hear(NSWorkspace.willSleepNotification) { $0.light.mark(off: true); $0.before = Self.holds() }
            hear(NSWorkspace.didWakeNotification) { if let b = $0.before, let n = Self.holds() { $0.slept += max(0, b - n) }; $0.before = nil }
        }
        queue.async { if want { self.trim(); self.look() } else { self.last = nil } }
    }
    func changed() { if on { queue.async { self.look() } } }
    func clear() { queue.async { try? FileManager.default.removeItem(at: Self.file); self.last = nil; self.look() } }
    func finish() { queue.sync { if on { look(end: true) } } }

    private func look(end: Bool = false) {
        guard on || end, let i = Charge.Info.read() else { return }
        guard let was = last else { if i.plugged { fresh = true } else { if i.percent > Self.left { fresh = true }; start(i) }; return }
        guard i.percent != was.percent || i.plugged || end else { return } // only the time left has changed
        let now = Self.counts(), chip = Self.chip(), load = Load.read(); light.mark()
        write(Self.drains(was.counts, now, rest: Self.rest(was.chip, chip, screen: light.joules, asleep: slept), real: Load.joules(was.load, load).map { $0 + slept }, percent: Double(max(0, was.percent - i.percent)), full: i.full, seconds: Date().timeIntervalSince(was.at), at: Date(), fresh: fresh, owner: Self.owner))
        if !i.plugged, !end { Hog.look() }
        fresh = i.plugged; Self.left = i.percent; light.start(); slept = 0
        if i.plugged || end { last = nil } else { last = (at: Date(), percent: i.percent, counts: was.counts.merging(now) { $1 }, chip: chip, load: load) } // a group without programs at the moment keeps its number
    }
    /// The percentage at the last look, also from before a restart. More than that at the next start means it was charged in between.
    private static var left: Int { get { Store.defaults.object(forKey: "batteryLeft") as? Int ?? 100 } set { Store.defaults.set(newValue, forKey: "batteryLeft") } }
    private func start(_ i: Charge.Info) { Self.left = i.percent; light.start(); slept = 0; before = nil; last = (at: Date(), percent: i.percent, counts: Self.counts(), chip: Self.chip(), load: Load.read()) }

    /// What the whole Mac uses. macOS adds up its power about once a second, and tells the sum and how often it did so once a minute.
    struct Load {
        var sum = 0.0, times = 0.0, now = -1.0, up = 0.0 // milliwatts, watts, and seconds the Mac was awake
        static func read() -> Load {
            var l = Load(now: dh_watts("PSTR"), up: Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9)
            let s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSmartBattery")); guard s != 0 else { return l }; defer { IOObjectRelease(s) }
            if let d = IORegistryEntryCreateCFProperty(s, "PowerTelemetryData" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any], let a = d["AccumulatedSystemLoad"] as? NSNumber, let n = d["SystemLoadAccumulatorCount"] as? NSNumber { l.sum = a.doubleValue; l.times = n.doubleValue }
            return l
        }
        /// Between two readings. When there is no new sum yet, the power at both ends has to do.
        static func joules(_ a: Load, _ b: Load) -> Double? {
            let s = b.up - a.up, n = b.times - a.times; guard s > 0 else { return nil }
            if n > 0, b.sum > a.sum { let w = (b.sum - a.sum) / n / 1000; if w < 500 { return w * s } }
            return a.now > 0 && b.now > 0 ? (a.now + b.now) / 2 * s : nil
        }
    }
    /// What the battery holds right now, in joules, finer than whole percents.
    static func holds() -> Double? {
        let s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSmartBattery")); guard s != 0 else { return nil }; defer { IOObjectRelease(s) }
        return (IORegistryEntryCreateCFProperty(s, "AppleRawCurrentCapacity" as CFString, nil, 0)?.takeRetainedValue() as? NSNumber).map { $0.doubleValue / 1000 * 11.55 * 3600 }
    }
    static func chip() -> Chip { var c = Chip(); c.known = dh_chip(&c.processor, &c.graphics, &c.memory); return c }
    static func rest(_ a: Chip, _ b: Chip, screen: Double, asleep: Double) -> Rest {
        guard a.known, b.known else { return Rest(screen: screen, asleep: asleep) }
        return Rest(processor: max(0, b.processor - a.processor), graphics: max(0, b.graphics - a.graphics), memory: max(0, b.memory - a.memory), screen: screen, asleep: asleep)
    }
    /// The app a group belongs to: its first program, which macOS itself started. Parts of macOS come back as such.
    static func owner(_ c: Count) -> AppRef? {
        let first = c.pids.count < 2 ? c.pids.first : c.pids.filter { dh_parent($0) == 1 }.min { dh_started($0) < dh_started($1) } ?? c.pids.first
        guard let first else { return nil }; let a = Owner.of(first, name: "").app; return a.path.isEmpty ? nil : ours(a)
    }
    static func ours(_ a: AppRef) -> AppRef {
        let p = a.path; guard a.bundleID != "com.apple.finder", ["/System/Library/", "/System/Cryptexes/", "/System/DriverKit/", "/System/iOSSupport/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"].contains(where: p.hasPrefix) else { return a }
        return AppRef(name: ((p as NSString).lastPathComponent as NSString).deletingPathExtension, path: Part.macos.id, bundleID: "")
    }
    static func counts() -> [UInt64: Count] {
        var p = [pid_t](repeating: 0, count: 8192); let n = Int(proc_listallpids(&p, Int32(p.count * 4))); var out: [UInt64: Count] = [:]
        for x in p.prefix(max(0, n)) where x > 0 {
            var g: UInt64 = 0; guard dh_group(x, &g) else { continue }
            if out[g] == nil { var c = Count(); guard dh_group_use(g, &c.processor, &c.graphics, &c.alive) else { continue }; out[g] = c }
            out[g]!.pids.append(x)
        }
        return out
    }
    /// How much each app used between two readings, in joules. One that is new counts from its start, but not when it is older than the first reading.
    static func between(_ a: [UInt64: Count], _ b: [UInt64: Count], seconds: Double) -> [UInt64: Double] {
        var out: [UInt64: Double] = [:]
        for (g, n) in b { if let o = a[g] { if n.used > o.used { out[g] = n.used - o.used } } else if n.alive <= seconds + 2, n.used > 0 { out[g] = n.used } }
        return out
    }
    /// The lines for the file: the whole Mac first, then every app, then the parts of the Mac. Together the lines are everything.
    static func drains(_ a: [UInt64: Count], _ b: [UInt64: Count], rest r: Rest, real: Double?, percent: Double, full: Double, seconds: Double, at: Date, fresh: Bool, owner: (Count) -> AppRef?) -> [Drain] {
        let t = at.timeIntervalSince1970.rounded(), use = between(a, b, seconds: seconds), apart = use.values.reduce(0, +), least = max(0.02, apart / 2000) // not worth asking for a name
        var apps: [String: Drain] = [:], macos: [String: Double] = [:], small = 0.0
        for (g, j) in use {
            guard j > least, let o = owner(b[g]!) else { small += j; continue }
            if o.path == Part.macos.id { macos[Part.plain(o.name), default: 0] += j } else { apps[o.id, default: Drain(at: t, app: o.id, name: o.name, path: o.path)].joules += j }
        }
        // What the chip used beyond all of that was for the core of macOS, and for programs that came and went.
        let core = max(0, r.processor + r.graphics - apart), sum = apart + core + r.memory + r.screen + r.asleep
        let all = max(real ?? percent / 100 * full, sum), line = all / 200 // the parts can't have used more than everything
        for (k, d) in apps where d.joules < line { small += d.joules; apps[k] = nil }
        func part(_ p: Part, _ j: Double, _ n: String = "") -> Drain { Drain(at: t, app: p.id, name: n, joules: j) }
        var parts = [part(.screen, r.screen), part(.memory, r.memory), part(.small, small), part(.asleep, r.asleep), part(.other, all - sum), part(.macos, core + macos.values.filter { $0 < line }.reduce(0, +))].filter { $0.joules > 0.005 }
        parts += macos.filter { $0.value >= line }.sorted { $0.value > $1.value }.map { part(.macos, $0.value, $0.key) }
        return [Drain(at: t, joules: real == nil ? all : percent / 100 * full, full: full, seconds: seconds, fresh: fresh, real: real == nil ? nil : all)] + apps.values.sorted { $0.joules > $1.joules } + parts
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
            let k = "\(Int(d.at / 3600)) \(d.app) \(d.app.hasPrefix(Part.prefix) ? d.name : "") \(d.app.isEmpty && d.real != nil)"
            if let i = place[k] { out[i].joules += d.joules; out[i].seconds += d.seconds; if let w = d.real { out[i].real = (out[i].real ?? 0) + w }; out[i].fresh = out[i].fresh || d.fresh } else { place[k] = out.count; out.append(d) }
        }
        return out
    }
    static func load() -> [Drain] { let d = JSONDecoder(); return ((try? Data(contentsOf: file)) ?? Data()).split(separator: 10).compactMap { try? d.decode(Drain.self, from: Data($0)) } }

    // MARK: For the page

    static let spans: [(String, Double)] = [("Since unplugged", 0), ("Past day", 86400), ("Past 7 days", 7 * 86400), ("Past 30 days", 30 * 86400)]
    struct Share: Identifiable, Equatable { let app: AppRef, percent: Double; var part: Part?, note = ""; var id: String { part?.id ?? app.id }; var name: String { part?.title ?? app.name } }
    /// Percent of a full battery for the whole Mac, and for each app and part. Together they are the whole. Also how long the Mac ran on it.
    /// What is gone from the battery is shared out by what each really used, so jumps of the percentage don't end up with anybody.
    static func shares(_ all: [Drain], span: Int, now: Date = Date()) -> (total: Double, seconds: Double, apps: [Share]) {
        let from = span == 0 ? all.last { $0.fresh }?.at ?? 0 : now.timeIntervalSince1970 - spans[span].1, l = all.filter { $0.at >= from }
        func percent(_ d: Drain) -> Double { d.full > 0 ? d.joules / d.full * 100 : 0 }
        let whole = l.filter(\.app.isEmpty), total = whole.reduce(0) { $0 + percent($1) }, known = whole.filter { $0.real != nil }, real = known.reduce(0) { $0 + ($1.real ?? 0) }, each = real > 0 ? known.reduce(0) { $0 + percent($1) } / real : 0
        var apps: [String: (AppRef, Double)] = [:], parts: [Part: Double] = [:], inside: [String: Double] = [:], sum = 0.0, k = 0.0, measured = false
        for d in l {
            if d.app.isEmpty { measured = d.real != nil; k = measured ? each : d.full > 0 ? 100 / d.full : 0; continue }
            let p = d.joules * k, part = d.app.hasPrefix(Part.prefix) ? Part(rawValue: String(d.app.dropFirst(Part.prefix.count))) ?? .other : nil; if part == .other, !measured { continue }
            sum += p; guard let part else { apps[d.app, default: (AppRef(name: d.name, path: d.path, bundleID: d.app == d.path ? "" : d.app), 0)].1 += p; continue }
            parts[part, default: 0] += p; if part == .macos, !d.name.isEmpty { inside[d.name, default: 0] += p }
        }
        if total - sum > 0.02 { parts[.old, default: 0] += total - sum }
        return (total, whole.reduce(0) { $0 + $1.seconds }, (apps.values.map { Share(app: $0.0, percent: $0.1) } + parts.map { share($0.key, $0.value, inside: inside) }).filter { $0.percent > 0 }.sorted { $0.percent > $1.percent })
    }
    static func share(_ p: Part, _ v: Double, inside: [String: Double] = [:]) -> Share {
        let l = p == .macos ? inside.filter { $0.value > v / 20 }.sorted { $0.value > $1.value }.prefix(3).map(\.key) : []
        return Share(app: AppRef(name: p.title, path: p.id, bundleID: ""), percent: v, part: p, note: l.isEmpty ? "" : "Mostly " + l.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))
    }
    static func text(_ p: Double) -> String { p < 0.05 ? "under 0.1%" : p < 9.95 ? String(format: "%.1f%%", p) : "\(Int(p.rounded()))%" }
}
