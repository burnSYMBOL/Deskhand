import AppKit
import CPriv

/// Keeps chosen apps off the internet by closing each connection the moment it opens.
/// No password, no system extension: it only touches processes that belong to the signed-in user.
final class Firewall {
    static let shared = Firewall()
    private let queue = DispatchQueue(label: "net", qos: .userInteractive)
    private var watching = false
    private var fast: DispatchSourceTimer?
    private var known = Set<pid_t>()           // every process looked at so far
    private var targets: [pid_t: Target] = [:] // running processes of blocked apps
    private var rules: [(id: String, prefix: String)] = []
    private var tick = 0, quick = false
    private var young: [pid_t: UInt64] = [:]  // new processes, and until when to keep checking them
    private var listed: [pid_t] = [] // the process list as it was last time
    private struct Target { let app: String; var channels = 0 }

    /// How often each blocked app was stopped since Deskhand started. Read on the main thread.
    private(set) var stops: [String: Int] = [:]
    private(set) var lastStop: [String: Date] = [:]
    private var pending: [String: Int] = [:]

    func update() {
        let p = Store.shared.now
        let r = p.netOn ? p.blocked.map { (id: $0.id, prefix: $0.path) } : []
        queue.async { [self] in
            rules = r; known = []; targets = [:]; listed = []; young = [:]; quick = false
            fast?.cancel(); fast = nil
            guard !rules.isEmpty else { return }
            if !watching { watching = dh_watch_connections(queue) { [weak self] in self?.connection($0! as NSDictionary) } }
            scan(cutNew: true)
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(40), leeway: .milliseconds(5))
            t.setEventHandler { [weak self] in self?.step() }
            t.resume(); fast = t
        }
    }

    func stop() { queue.sync { rules = []; targets = [:]; fast?.cancel(); fast = nil } }

    static func path(_ pid: pid_t) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &b, 4096) > 0 ? String(cString: b) : ""
    }

    static func matches(_ path: String, _ rule: String) -> Bool { !path.isEmpty && (path == rule || path.hasPrefix(rule + "/")) }

    /// The blocked app a process belongs to: by where its program is, or by the app it works for.
    private func rule(for pid: pid_t) -> String? {
        let own = Self.path(pid)
        if let r = rules.first(where: { Self.matches(own, $0.prefix) }) { return r.id }
        let boss = dh_responsible(pid)
        guard boss != pid, boss > 1 else { return nil }
        let p = Self.path(boss)
        return rules.first { Self.matches(p, $0.prefix) }?.id
    }

    /// Finds processes that started since last time.
    private func scan(cutNew: Bool) {
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * 4)))
        guard n > 0 else { return }
        let list = Array(pids[0..<min(n, pids.count)])
        let time = DispatchTime.now().uptimeNanoseconds
        // A process starts out under the name of the one that launched it, and says who it works for a moment later.
        for (pid, until) in young {
            if targets[pid] == nil, let id = rule(for: pid) { target(pid, id, cutNew) }
            if targets[pid] != nil || time > until { young[pid] = nil }
        }
        if list == listed { return } // nothing started or ended
        listed = list
        let now = Set(list.filter { $0 > 1 })
        for pid in now.subtracting(known) {
            if let id = rule(for: pid) { target(pid, id, cutNew) } else if !known.isEmpty { young[pid] = time + 2_000_000_000 } // the first look only finds ones that settled long ago
        }
        for gone in known.subtracting(now) { targets[gone] = nil; young[gone] = nil }
        known = now
    }
    private func target(_ pid: pid_t, _ id: String, _ cutNew: Bool) {
        targets[pid] = Target(app: id)
        if cutNew { cut(pid, id, count: dh_scan(pid, true).inet > 0) }
    }

    /// Runs 200 times a second while a blocked app is running (under 2 microseconds for each), and 25 times a second otherwise.
    private func step() {
        tick &+= 1
        if !quick || tick % 4 == 0 { scan(cutNew: true) }
        if quick == targets.isEmpty {
            quick.toggle()
            fast?.schedule(deadline: .now(), repeating: .milliseconds(quick ? 5 : 40), leeway: quick ? .microseconds(500) : .milliseconds(5))
        }
        guard quick else { if !pending.isEmpty { flush() }; return }
        let deep = tick % 20 == 0
        for (pid, t) in targets {
            let f = dh_scan(pid, deep)
            // A channel is a connection made with Apple's networking library, which the watcher below can't see. Cut on every look:
            // an app reconnects within milliseconds, so the number of channels alone doesn't show that there is a new one.
            if f.channels > 0 || deep && f.inet > 0 { cut(pid, t.app, count: Int(f.channels) > t.channels) }
            if Int(f.channels) != t.channels { targets[pid]?.channels = Int(f.channels) }
        }
        if deep { flush() }
    }

    private func connection(_ d: NSDictionary) {
        guard !rules.isEmpty else { return }
        let real = (d["processID"] as? NSNumber)?.int32Value ?? 0, acting = (d["epid"] as? NSNumber)?.int32Value ?? 0
        for pid in Set([real, acting]) where pid > 1 {
            let id = targets[pid]?.app ?? rule(for: pid)
            guard let id else { continue }
            if targets[pid] == nil { targets[pid] = Target(app: id); known.insert(pid) }
            if let a = d["remoteAddress"] as? Data, Self.isLoopback(a) { continue }
            let tcp = (d["provider"] as? String ?? "").hasPrefix("TCP")
            cut(pid, id, count: tcp)
            if let a = d["remoteAddress"] as? Data, let (host, port) = Links.read(a), port != 0 { DispatchQueue.main.async { Traffic.shared.stopped(pid, tcp ? "TCP" : "UDP", host, port) } }
        }
    }

    static func isLoopback(_ a: Data) -> Bool {
        let b = [UInt8](a)
        guard b.count >= 8 else { return false }
        if b[1] == UInt8(AF_INET) { return b[4] == 127 }
        if b[1] == UInt8(AF_INET6), b.count >= 24 { return b[8..<23].allSatisfy { $0 == 0 } && b[23] == 1 }
        return false
    }

    private func cut(_ pid: pid_t, _ app: String, count: Bool) {
        dh_cut(pid)
        if count { pending[app, default: 0] += 1 }
    }
    private func flush() {
        guard !pending.isEmpty else { return }
        let p = pending; pending = [:]
        DispatchQueue.main.async {
            for (k, v) in p { self.stops[k, default: 0] += v; self.lastStop[k] = Date() }
        }
    }
}

/// Every connection, and how much every app is sending and receiving, from Apple's own `nettop`. Only runs while its page is open.
final class Traffic: ObservableObject {
    static let shared = Traffic()
    struct App: Identifiable { let ref: AppRef; var down = 0.0, up = 0.0, total = 0.0, seen = Date(); var id: String { ref.id } }
    @Published private(set) var apps: [String: App] = [:]
    @Published private(set) var history: [(down: Double, up: Double)] = Array(repeating: (0, 0), count: 60)
    private var task: Process?
    private var buffer = Data()
    private var owner: [pid_t: AppRef] = [:]
    private var round: [String: (AppRef, Double, Double)] = [:]
    private var rounds = 0
    /// Every connection there is, plus those that ended or were stopped in the last few seconds.
    @Published private(set) var links: [Link] = []
    private var found: [String: Link] = [:], bytes: [String: (Double, Double)] = [:], who: [pid_t: Owner] = [:], current: (pid: pid_t, name: String)?

    func start() {
        guard task == nil else { return }
        rounds = 0; buffer = Data(); owner = [:]; round = [:]; found = [:]; bytes = [:]; who = [:]; current = nil
        let t = Process(), out = Pipe()
        t.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        t.arguments = ["-L", "0", "-s", "1", "-x", "-n", "-J", "state,bytes_in,bytes_out"]
        t.standardOutput = out; t.standardError = FileHandle.nullDevice; t.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.feed(d) }
        }
        do { try t.run(); task = t } catch { task = nil }
    }
    func stop() { task?.terminate(); task = nil }

    private func feed(_ d: Data) {
        buffer.append(d)
        while let i = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...i)
            // Each round starts with a line of column names.
            if line.hasPrefix(",") || line.hasPrefix("time") { finish(); continue }
            if let r = Links.parse(line) { add(r) } else if let r = Self.parse(line) { current = (r.pid, String(r.key[..<r.key.lastIndex(of: ".")!])) }
        }
    }
    /// "Google Chrome H.812,,5120,900," -> (812, 5120, 900)
    static func parse(_ line: String) -> (key: String, pid: pid_t, down: Double, up: Double)? {
        let c = line.split(separator: ",", omittingEmptySubsequences: false)
        guard c.count >= 4, !c[0].contains("<->"), let dot = c[0].lastIndex(of: "."), let pid = pid_t(c[0][c[0].index(after: dot)...]), let a = Double(c[2]), let b = Double(c[3]) else { return nil }
        return (String(c[0]), pid, a, b)
    }
    private func owner(_ pid: pid_t, _ name: String) -> Owner {
        if let o = who[pid] { return o }
        let o = Owner.of(pid, name: name); who[pid] = o
        return o
    }
    /// One connection of the program whose line came before it.
    private func add(_ r: Links.Row) {
        guard let c = current, !r.inside else { return }
        let id = "\(c.pid) \(r.proto) \(r.local) \(r.address) \(r.port)", old = bytes[id], o = owner(c.pid, c.name)
        bytes[id] = (r.down, r.up)
        var l = found[id] ?? Link(id: id, app: o.app, part: o.part, pid: c.pid, mine: o.mine, proto: r.proto, local: r.local, address: r.address, port: r.port)
        l.state = Links.state(r); l.seen = Date(); l.total = r.down + r.up
        // Something that wasn't there a second ago started from nothing; on the first look nobody knows.
        let from = old ?? (rounds == 0 ? (r.down, r.up) : (0, 0)); l.down = max(0, r.down - from.0); l.up = max(0, r.up - from.1)
        if l.state != .waiting || l.rate > 0, let ref = app(c.pid) { let sum = round[ref.id] ?? (ref, 0, 0); round[ref.id] = (ref, sum.1 + l.down, sum.2 + l.up) }
        found[id] = l
    }
    /// A blocked app tried to connect. The same try to the same place is one line with a count.
    func stopped(_ pid: pid_t, _ proto: String, _ host: String, _ port: Int) {
        guard task != nil else { return }
        let o = owner(pid, ""), id = "stopped \(o.app.id) \(proto) \(host) \(port)"
        var l = found[id] ?? Link(id: id, app: o.app, part: o.part, pid: pid, mine: o.mine, proto: proto, local: "", address: host, port: port)
        l.state = .stopped; l.tries += 1; l.seen = Date()
        found[id] = l
    }
    private func listLinks() {
        let p = Store.shared.now, off = p.netOn ? Set(p.blocked.map(\.id)) : [], now = Date()
        for (id, var l) in found {
            let age = now.timeIntervalSince(l.seen)
            if age > (l.state == .stopped && id.hasPrefix("stopped") ? 60 : 8) { found[id] = nil; bytes[id] = nil; continue }
            if !id.hasPrefix("stopped") {
                if age > 1.6 { l.state = .closed; l.down = 0; l.up = 0 }
                if off.contains(l.app.id), l.state != .waiting { l.state = .stopped; l.down = 0; l.up = 0 }
            }
            l.name = HostNames.shared.name(l.address)
            found[id] = l
        }
        links = Array(found.values)
    }

    private func app(_ pid: pid_t) -> AppRef? {
        if let r = owner[pid] { return r }
        for p in [dh_responsible(pid), pid] {
            let path = Firewall.path(p)
            if let r = path.range(of: ".app/") {
                let a = AppRef(url: URL(fileURLWithPath: String(path[..<r.lowerBound]) + ".app"))
                owner[pid] = a
                return a
            }
        }
        return nil
    }
    private func finish() {
        listLinks()
        guard !round.isEmpty else { return }
        rounds += 1
        var next = apps
        for k in next.keys { next[k]!.down = 0; next[k]!.up = 0 }
        for (k, v) in round {
            var a = next[k] ?? App(ref: v.0)
            a.down = v.1; a.up = v.2; a.total += v.1 + v.2; a.seen = Date()
            next[k] = a
        }
        apps = next.filter { $0.value.seen.timeIntervalSinceNow > -30 }
        history.removeFirst()
        history.append((round.values.reduce(0) { $0 + $1.1 }, round.values.reduce(0) { $0 + $1.2 }))
        round = [:]
        if rounds % 30 == 0 { owner = [:]; who = [:] }
    }
    static func rate(_ b: Double) -> String {
        if b < 1 { return "0 KB/s" }
        if b < 1_000_000 { return String(format: b < 10_000 ? "%.1f KB/s" : "%.0f KB/s", b / 1000) }
        return String(format: "%.1f MB/s", b / 1_000_000)
    }
    /// Made-up numbers for pictures of the page.
    func fake(_ a: [App], _ l: [Link]) {
        links = l
        apps = Dictionary(uniqueKeysWithValues: a.map { ($0.id, $0) })
        history = (0..<60).map { i in let x = Double(i); return (700_000 + 600_000 * sin(x / 6) * cos(x / 13), 160_000 + 120_000 * cos(x / 4)) }
    }
}
