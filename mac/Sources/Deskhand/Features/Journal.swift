import AppKit
import CPriv

/// One line of the log: a program, a place, and when. The same again within a minute is counted, not repeated.
struct Visit: Codable, Equatable {
    var at: Date
    var name: String, path: String, app: String // app is the id its settings go by
    var host: String, port: Int, proto: String // host is empty when the connection was over before it could be read
    var stopped = false, incoming = false
    var n = 1
    func same(_ o: Visit) -> Bool { path == o.path && app == o.app && host == o.host && port == o.port && proto == o.proto && stopped == o.stopped && incoming == o.incoming && abs(at.timeIntervalSince(o.at)) < 60 }
    enum CodingKeys: String, CodingKey { case at = "t", name = "a", path = "p", app = "i", host = "h", port = "o", proto = "k", stopped = "s", incoming = "c", n = "n" }
}

/// Writes down which program connected where, if the user wants that. It does nothing until macOS reports a connection, then reads the list of
/// connections once with Apple's `nettop`, which takes a few hundredths of a second. Everything stays in one file on this Mac.
final class Journal {
    static let shared = Journal()
    static let keep = 30.0 * 86400, most = 20_000_000
    static var file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Deskhand/connections.log")
    private let queue = DispatchQueue(label: "journal", qos: .utility)
    private var on = false, looking = false, again = false, open = Set<String>(), told: [(pid: pid_t, port: Int, proto: String, at: Date)] = []
    private var who: [pid_t: (Owner, Date)] = [:], batch: [Visit] = [], writing = false, recent: [String: Date] = [:], tries: [String: Date] = [:]
    private(set) var looks = 0

    func set(_ want: Bool) { queue.async { [self] in if want == on { return }; on = want; open = []; told = []; who = [:]; if want { trim(); look() } else { write() } } }
    func clear() { queue.async { [self] in batch = []; try? FileManager.default.removeItem(at: Self.file) } }
    func finish() { queue.sync { write() } }

    /// A program is connecting. Only who and to which port is known by now.
    func heard(_ pids: [pid_t], _ port: Int, _ proto: String) {
        queue.async { [self] in
            guard on else { return }
            if let pid = pids.first(where: { $0 > 1 }) { _ = owner(pid); told.append((pid, port, proto, Date())) } // it may be gone in a moment
            if looking { again = true; return }
            looking = true; queue.asyncAfter(deadline: .now() + 0.35) { self.look() }
        }
    }
    /// An ordinary socket, where macOS tells the address too.
    func saw(_ pid: pid_t, _ host: String, _ port: Int, _ proto: String, stopped: Bool) {
        queue.async { [self] in guard on, pid > 1, wanted(host, port) else { return }; note(pid, "", host, port, proto, stopped: stopped, incoming: false) }
    }
    /// A program was cut off, maybe before macOS could say where it wanted to go. That it tried is worth a line in any case.
    func tried(_ pid: pid_t) {
        queue.async { [self] in
            guard on, pid > 1 else { return }; let o = owner(pid)
            queue.asyncAfter(deadline: .now() + 1) { [self] in // the address may still come
                guard on else { return }; let now = Date()
                if let t = tries[o.app.id], now.timeIntervalSince(t) < 5 { return }
                note(pid, "", "", 0, "TCP", stopped: true, incoming: false)
            }
        }
    }
    private func wanted(_ host: String, _ port: Int) -> Bool { !Links.isLocal(host) && host != "0.0.0.0" && host != "::" && !host.hasPrefix("127.") && host != "::1" && port != 0 }
    private func owner(_ pid: pid_t, _ name: String = "") -> Owner {
        if let (o, t) = who[pid], -t.timeIntervalSinceNow < 60 { return o }
        if who.count > 500 { who = [:] }
        let o = Owner.of(pid, name: name); who[pid] = (o, Date()); return o
    }
    private func note(_ pid: pid_t, _ name: String, _ host: String, _ port: Int, _ proto: String, stopped: Bool, incoming: Bool) {
        let o = owner(pid, name), key = "\(o.app.id) \(host) \(port) \(stopped)", now = Date()
        if o.app.name == "mDNSResponder" || o.app.name.isEmpty { return } // looks up names for everybody
        told.removeAll { $0.pid == pid && $0.port == port }
        if let t = recent[key], now.timeIntervalSince(t) < 1.5 { return } // the watcher and the list told about the same one
        if recent.count > 500 { recent = recent.filter { now.timeIntervalSince($0.value) < 5 } }; recent[key] = now
        if stopped { if tries.count > 500 { tries = [:] }; tries[o.app.id] = now }
        add(Visit(at: now, name: o.app.name, path: o.app.path, app: o.app.id, host: host, port: port, proto: proto, stopped: stopped, incoming: incoming))
    }
    private func add(_ v: Visit) {
        if let i = batch.lastIndex(where: { $0.same(v) }) { batch[i].n += v.n; batch[i].at = v.at } else { batch.append(v) }
        if !writing { writing = true; queue.asyncAfter(deadline: .now() + 3) { self.writing = false; self.write() } }
    }

    private func look() {
        defer { queue.asyncAfter(deadline: .now() + 2) { [self] in looking = false; if again { again = false; looking = true; look() } } } // at most once every two seconds, and only while something connects
        guard on else { return }; looking = true; looks += 1
        let t = Process(), out = Pipe(); t.executableURL = URL(fileURLWithPath: "/usr/bin/nettop"); t.arguments = ["-L", "1", "-x", "-n", "-J", "state,bytes_in,bytes_out"]
        t.standardOutput = out; t.standardError = FileHandle.nullDevice; t.standardInput = FileHandle.nullDevice
        guard (try? t.run()) != nil else { return }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); t.waitUntilExit()
        let rows = Self.read(text), now = Set(rows.map(\.id))
        for r in rows where !open.contains(r.id) && wanted(r.row.address, r.row.port) { let o = owner(r.pid, r.name); note(r.pid, r.name, r.row.address, r.row.port, r.row.proto, stopped: isCut(o), incoming: r.incoming) }
        open = now
        // What was reported and is gone already: at least the program and the port are known.
        let old = told.filter { -$0.at.timeIntervalSinceNow > 0.3 }; told.removeAll { -$0.at.timeIntervalSinceNow > 0.3 }
        for x in old where x.port != 0 && x.port != 53 && x.port != 5353 && !rows.contains(where: { $0.pid == x.pid && $0.row.port == x.port }) { note(x.pid, "", "", x.port, x.proto, stopped: isCut(owner(x.pid)), incoming: false) }
    }
    private func isCut(_ o: Owner) -> Bool { let p = Store.shared.now; return p.netOn && (p.isCut(o.app) || p.askOn && Firewall.shared.isHeld(o.app.path)) }

    struct Row { let pid: pid_t, name: String, row: Links.Row, incoming: Bool; var id: String { "\(pid) \(row.proto) \(row.local) \(row.address) \(row.port)" } }
    /// Every connection with somebody else. One is incoming when a program was waiting on the very port it arrived at.
    static func read(_ text: String) -> [Row] {
        var all: [(pid_t, String, Links.Row)] = [], now: (pid: pid_t, name: String)?
        for l in text.split(separator: "\n") { let l = String(l); if let r = Links.parse(l) { if let c = now, !r.inside { all.append((c.pid, c.name, r)) } } else if let p = Traffic.parse(l) { now = (p.pid, String(p.key[..<p.key.lastIndex(of: ".")!])) } }
        func end(_ r: Links.Row) -> Int { Links.split(r.local[...], r.local.filter { $0 == ":" }.count > 1).1 }
        let doors = Set(all.filter { $0.2.proto == "TCP" && $0.2.address == "*" }.map { end($0.2) }).subtracting([0])
        return all.filter { $0.2.address != "*" }.map { Row(pid: $0.0, name: $0.1, row: $0.2, incoming: $0.2.proto == "TCP" && doors.contains(end($0.2))) }
    }

    // MARK: The file
    private func write() {
        guard !batch.isEmpty else { return }
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; var d = Data(); for v in batch { if let x = try? e.encode(v) { d.append(x); d.append(10) } }; batch = []
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: Self.file.path) { FileManager.default.createFile(atPath: Self.file.path, contents: nil, attributes: [.posixPermissions: 0o600]) } // for this user only
        guard let h = try? FileHandle(forWritingTo: Self.file) else { return }
        let size = (try? h.seekToEnd()) ?? 0; try? h.write(contentsOf: d); try? h.close(); if size > Self.most { trim() }
    }
    /// Lets go of what is older than 30 days, and of the older half when the file still is too big.
    private func trim() {
        guard let d = try? Data(contentsOf: Self.file) else { return }
        let new = Self.trimmed(d, now: Date()); if new.count != d.count { try? new.write(to: Self.file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path) }
    }
    static func trimmed(_ d: Data, now: Date, most: Int = Journal.most) -> Data {
        var l = d.split(separator: 10).filter { x in (try? decoder.decode(Visit.self, from: Data(x))).map { now.timeIntervalSince($0.at) < keep } ?? false }
        if l.reduce(0, { $0 + $1.count + 1 }) > most { l = Array(l[(l.count / 2)...]) }
        var out = Data(); for x in l { out.append(contentsOf: x); out.append(10) }; return out
    }
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()
    static func load() -> [Visit] { ((try? Data(contentsOf: file)) ?? Data()).split(separator: 10).compactMap { try? decoder.decode(Visit.self, from: Data($0)) } }

    // MARK: For the page
    static let spans: [(String, Double)] = [("Past 5 minutes", 300), ("Past hour", 3600), ("Past day", 86400), ("Past 7 days", 7 * 86400), ("Past 30 days", 30 * 86400)]
    struct Group: Identifiable { let app: AppRef; var visits: [Visit], n = 0, stopped = 0, last = Date.distantPast, new = false, incoming = false; var id: String { app.id } }
    /// One entry per program, the latest first. New means: never seen before this stretch, in a log that goes back further.
    static func groups(_ all: [Visit], since: Double, now: Date = Date()) -> [Group] {
        let from = now.addingTimeInterval(-since), begin = all.map(\.at).min() ?? now, before = Set(all.filter { $0.at < from }.map(\.app)); var g: [String: Group] = [:]
        for v in all where v.at >= from {
            var x = g[v.app] ?? Group(app: AppRef(name: v.name, path: v.path, bundleID: v.app == v.path ? "" : v.app), visits: [])
            x.n += v.n; if v.stopped { x.stopped += v.n }; if v.incoming { x.incoming = true }; x.last = max(x.last, v.at)
            if let i = x.visits.firstIndex(where: { $0.host == v.host && $0.port == v.port && $0.proto == v.proto && $0.stopped == v.stopped && $0.incoming == v.incoming }) { x.visits[i].n += v.n; x.visits[i].at = max(x.visits[i].at, v.at) } else { x.visits.append(v) }
            g[v.app] = x
        }
        return g.values.map { var x = $0; x.new = begin < from && !before.contains(x.id); x.visits.sort { $0.at > $1.at }; return x }.sorted { $0.last > $1.last }
    }
    /// For a spreadsheet, or for somebody who knows about these things.
    static func table(_ v: [Visit]) -> String {
        // A name that starts like a formula must not become one in a spreadsheet.
        func q(_ s: String) -> String { let s = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s; return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let f = ISO8601DateFormatter()
        return "Time,App,Address,Port,Type,Direction,Stopped,Count,Program\r\n" + v.map { [f.string(from: $0.at), q($0.name), q($0.host), "\($0.port)", $0.proto, $0.incoming ? "in" : "out", $0.stopped ? "yes" : "no", "\($0.n)", q($0.path)].joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
}
