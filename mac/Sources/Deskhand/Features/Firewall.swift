import AppKit
import CPriv
import dnssd

/// Keeps chosen apps off the internet by closing each connection the moment it opens.
/// No password, no system extension: it only touches processes that belong to the signed-in user.
///
/// It sleeps until macOS says that some program is connecting. Two things say so: the connection watcher reports ordinary sockets, and the
/// kernel's own log names the program behind every connection made with Apple's networking library, which the watcher can't see.
/// Only then does it look, 200 times a second for a moment, because an app that is cut off tries again within milliseconds.
final class Firewall {
    static let shared = Firewall()
    private let queue = DispatchQueue(label: "net", qos: .userInteractive)
    private var watching = false
    private let reports = Reports()
    private var fast: DispatchSourceTimer?, until: UInt64 = 0 // the looks after a report, and when they end
    private var hearing = false // whether reports come in; without them it has to keep looking
    private var targets: [pid_t: Target] = [:] // blocked processes that connected a moment ago
    private var rules: [(id: String, prefix: String)] = []
    private var counted: [(id: String, prefix: String)] = [], left: [String: Int] = [:] // apps let online for a number of connections
    private var asking = false, known = Set<String>(), logging = false, held = Set<String>() // new programs waiting for an answer
    private let heldLock = NSLock(); private var heldCopy = Set<String>()
    static var closed = false // the background copy that blocks while Deskhand is closed
    private var tick = 0, pace = 0 // milliseconds between looks
    private var young: [pid_t: UInt64] = [:] // new processes that connected before saying who they work for, and until when to ask
    private var busy: NSObjectProtocol?
    private struct Target { let app: String; var channels = 0 }
    /// How many looks were taken. For the checks.
    private(set) var looks = 0

    /// How often each blocked app was stopped since Deskhand started. Read on the main thread.
    private(set) var stops: [String: Int] = [:]
    private(set) var lastStop: [String: Date] = [:]
    private var pending: [String: Int] = [:]

    func update() {
        let p = Store.shared.now
        let r = p.netOn ? p.cut(closed: Self.closed).map { (id: $0.id, prefix: $0.path) } : []
        let c = p.netOn && !Self.closed ? p.blocked.filter { p.pass($0.id)?.links != nil }.map { (id: $0.id, prefix: $0.path) } : []
        let l = Dictionary(uniqueKeysWithValues: c.map { a in let x = p.pass(a.id)!; return (a.id, x.links! - (Passes.shared.used[x.id] ?? 0)) })
        queue.async { [self] in
            asking = p.askOn && p.netOn && !Self.closed; known = Set(p.askKnown); logging = p.logOn && !Self.closed
            held = asking ? held.filter { h in !known.contains(h) && !Self.listed(h, p.blocked) } : []; share()
            rules = r + held.map { (id: $0, prefix: $0) }; targets = [:]; young = [:]; counted = c; left = l; dh_ask_again(!c.isEmpty)
            let now = mach_absolute_time(); since = Dictionary(uniqueKeysWithValues: c.map { ($0.id, since[$0.id] ?? now) }); if c.isEmpty { sockets = [:] }
            guard !rules.isEmpty || !counted.isEmpty || asking || logging else { rest(); return }
            if !watching { watching = dh_watch_connections(queue) { [weak self] d, n in if let d { self?.connection(d as NSDictionary, n) } else { self?.ended(n) } } }
            // Without this macOS may answer late to save power, as it does for apps that have no window open.
            if busy == nil { busy = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Blocking") }
            reports.start(on: queue, heard: { [weak self] in self?.reported($0) }, state: { [weak self] in
                self?.hearing = $0; self?.everything()
                if !$0, self?.counted.isEmpty == false { DispatchQueue.main.async { Passes.shared.lost() } }
            }, joined: { [weak self] pids, port, proto in guard let s = self else { return }; s.joined(pids); if s.logging { Journal.shared.heard(pids, port, proto) } })
            everything()
        }
    }

    func lookAround() { queue.async { self.everything() } }
    func stop() { queue.sync { asking = false; logging = false; held = []; share(); rules = []; counted = []; targets = [:]; young = [:]; rest() } }
    private func share() { heldLock.lock(); heldCopy = held; heldLock.unlock() }
    /// From any thread: whether this program waits for an answer.
    func isHeld(_ path: String) -> Bool { heldLock.lock(); defer { heldLock.unlock() }; return heldCopy.contains(path) }
    /// A program nobody has answered for yet: cut it off right here and ask.
    private func fresh(_ pid: pid_t) -> Bool {
        guard asking, pid > 1, pid != getpid(), let w = Newcomer.who(pid), !known.contains(w) || swapped(pid, w), !Self.matches(Bundle.main.bundlePath, w), Newcomer.isMine(pid) else { return false }
        if Self.listed(w, Store.shared.now.blocked) { return false } // blocked, but online for a while
        if checking.contains(w) { return true }
        if held.insert(w).inserted { rules.append((id: w, prefix: w)); share() }
        if logging { Journal.shared.tried(pid) }
        target(pid, w); look(for: 2)
        DispatchQueue.main.async { Ask.shared.wants(w) }
        return true
    }
    private var sound: [String: String] = [:], checking = Set<String>()
    /// Whether a program that may go online isn't what it was: made by someone else, or by nobody known. Only looks closer when its file has changed.
    private func swapped(_ pid: pid_t, _ w: String) -> Bool {
        let s = Makers.stamp(w); if s.isEmpty || sound[w] == s { return false }
        guard Makers.has(w) != nil else { sound[w] = s; Makers.accept(w); return false } // seen for the first time
        if Makers.has(w)?.stamp == s { sound[w] = s; return false }
        func fine() -> Bool { let had = Makers.has(w), now = Makers.look(w, Makers.stamp(w)); guard Makers.judge(had, now) == .fine else { return false }; Makers.keep(w, now); sound[w] = now.stamp; return true }
        if fine() { return false }
        // It may be in the middle of an update, so it is held back right away but looked at once more before anybody is asked.
        if checking.insert(w).inserted {
            held.insert(w); rules.append((id: w, prefix: w)); share(); target(pid, w); look(for: 2)
            queue.asyncAfter(deadline: .now() + 1.5) { [self] in
                checking.remove(w)
                if fine() { held.remove(w); rules.removeAll { $0.id == w }; targets = targets.filter { $0.value.app != w }; share(); return }
                let was = Makers.has(w)?.name; known.remove(w); DispatchQueue.main.async { Ask.shared.wants(w, was: was) }
            }
        }
        return true
    }
    private func rest() {
        fast?.cancel(); fast = nil; hearing = false; reports.stop()
        if let busy { ProcessInfo.processInfo.endActivity(busy) }; busy = nil
    }

    static func path(_ pid: pid_t) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &b, 4096) > 0 ? String(cString: b) : ""
    }

    static func matches(_ path: String, _ rule: String) -> Bool { !path.isEmpty && (path == rule || path.hasPrefix(rule + "/")) }

    /// The blocked app a process belongs to: by where its program is, or by the app it works for.
    private func rule(for pid: pid_t) -> String? { Self.app(pid, in: rules) }
    private static func app(_ pid: pid_t, in list: [(id: String, prefix: String)]) -> String? {
        if list.isEmpty { return nil }
        if let id = named(path(pid), in: list) { return id }
        let boss = dh_responsible(pid)
        guard boss != pid, boss > 1 else { return nil }
        return named(path(boss), in: list)
    }
    /// By place, or by the app's own ID, so a second copy or one that was moved counts too.
    static func named(_ path: String, in list: [(id: String, prefix: String)]) -> String? {
        if let r = list.first(where: { matches(path, $0.prefix) }) { return r.id }
        guard list.contains(where: { $0.id != $0.prefix }), let a = Newcomer.app(path), let b = bundle(a) else { return nil }
        return list.first { $0.id == b }?.id
    }
    private static func listed(_ path: String, _ l: [AppRef]) -> Bool { l.contains { $0.path == path || !$0.bundleID.isEmpty && $0.bundleID == bundle(path) } }
    private static var bundles: [String: String] = [:], bundleLock = NSLock()
    /// The ID of the app at this place. Read from disk once.
    private static func bundle(_ app: String) -> String? {
        bundleLock.lock(); defer { bundleLock.unlock() }
        if let b = bundles[app] { return b }
        guard app.hasSuffix(".app"), let b = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String, !b.isEmpty else { return nil }
        bundles[app] = b; return b
    }

    /// These programs made one connection between them, by Apple's networking library.
    private func joined(_ pids: [pid_t]) { who(pids) { [weak self] id, pid in self?.count(id, pid) } }

    /// Finds out which counted app these programs belong to. A new helper program says so a moment later, and may be gone soon after.
    private func who(_ pids: [pid_t], tries: Int = 0, _ then: @escaping (String, pid_t) -> Void) {
        guard !counted.isEmpty else { return }
        for pid in pids where pid > 1 { if let id = Self.app(pid, in: counted) { then(id, pid); return } }
        if tries < 20, pids.contains(where: { $0 > 1 && (Self.age($0) ?? 9) < 2 }) { queue.asyncAfter(deadline: .now() + (tries < 10 ? 0.01 : 0.04)) { [weak self] in self?.who(pids, tries: tries + 1, then) } }
    }
    /// The first connection over the limit is cut right here, before anybody else hears of it.
    private func count(_ id: String, _ pid: pid_t) {
        guard let a = counted.first(where: { $0.id == id }) else { return }
        let n = (left[id] ?? 0) - 1; left[id] = n
        if n < 0 { counted.removeAll { $0.id == id }; rules.append(a); target(pid, id); look(for: 2); everything() }
        DispatchQueue.main.async { Passes.shared.connected(id) }
    }
    /// An ordinary socket. The watcher tells about it several times: first without an address, while its program certainly still runs, and with one later.
    struct Socket { var app: String?, pid: pid_t = 0, far = false, done = false }
    private var sockets: [Int64: Socket] = [:], since: [String: UInt64] = [:]
    private func socket(_ d: NSDictionary, _ number: Int64, _ pids: [pid_t]) {
        let born = (d["startAbsoluteTime"] as? NSNumber)?.uint64Value ?? .max
        if sockets[number] == nil {
            sockets[number] = Socket()
            who(pids) { [weak self] id, pid in guard let s = self, born > s.since[id] ?? 0 else { return }; s.sockets[number]?.app = id; s.sockets[number]?.pid = pid; s.settle(number) }
        }
        if Self.isReal(d) { sockets[number]?.far = true; settle(number) }
    }
    /// It is over. Who it belonged to may still be found out a moment later.
    private func ended(_ number: Int64) { if sockets[number] != nil { queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.sockets[number] = nil } } }
    private func settle(_ number: Int64) { if let s = sockets[number], !s.done, s.far, let a = s.app { sockets[number]?.done = true; count(a, s.pid) } }
    /// Whether a socket goes somewhere on the internet. Programs also open UDP ones that send nothing, only to find out which way is open.
    static func isReal(_ d: NSDictionary) -> Bool {
        guard let a = d["remoteAddress"] as? Data, let (_, port) = Links.read(a), ![0, 53, 5353].contains(port), !isLoopback(a) else { return false }
        return !(d["provider"] as? String ?? "").hasPrefix("UDP") || ["txBytes", "rxBytes"].contains { (d[$0] as? NSNumber)?.intValue ?? 0 > 0 }
    }

    /// Looks at every process once: when blocking starts, and whenever a report may have been missed.
    private func everything() {
        guard !rules.isEmpty else { return }
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * 4)))
        for pid in pids[0..<max(0, min(n, pids.count))] where pid > 1 { if targets[pid] == nil, let id = rule(for: pid) { target(pid, id) } }
        look(for: 2)
    }
    private func target(_ pid: pid_t, _ id: String) {
        targets[pid] = Target(app: id)
        cut(pid, id, count: dh_scan(pid, true).inet > 0)
    }

    /// The kernel said that this process is connecting.
    private func reported(_ pid: pid_t?) {
        guard !rules.isEmpty || asking else { return }
        guard let pid else { everything(); return } // some reports got lost
        if let id = rule(for: pid) { if logging { Journal.shared.tried(pid) }; if targets[pid] == nil { target(pid, id) } else { dh_cut(pid) }; look(for: 0.4) } else if !fresh(pid) { wait(for: pid) }
    }
    /// A process starts out under the name of the one that launched it, and says who it works for a moment later.
    private func wait(for pid: pid_t) {
        guard pid > 1, pid != getpid(), young[pid] == nil, let age = Self.age(pid), age < 2 else { return }
        young[pid] = DispatchTime.now().uptimeNanoseconds + 500_000_000; look(for: 0.5) // it is running already, so this can't take long
    }
    private static func age(_ pid: pid_t) -> Double? {
        var i = proc_bsdinfo(); let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, size) == size else { return nil }
        return max(0, Date().timeIntervalSince1970 - Double(i.pbi_start_tvsec) - Double(i.pbi_start_tvusec) / 1e6)
    }

    private func look(for seconds: Double) {
        until = max(until, DispatchTime.now().uptimeNanoseconds + UInt64(max(0, seconds) * 1e9))
        guard fast == nil else { hurry(); return }
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        pace = 0; defer { hurry() }
        t.setEventHandler { [weak self] in self?.step() }
        fast = t; t.resume()
    }
    /// Finding out who a new program works for can go slower than stopping a blocked one.
    private func hurry() {
        let want = targets.isEmpty && hearing ? 20 : 5
        if want != pace { pace = want; fast?.schedule(deadline: .now(), repeating: .milliseconds(want), leeway: .microseconds(500)) }
    }
    private func step() {
        tick &+= pace == 20 ? 4 - tick % 4 : 1; looks &+= 1
        let now = DispatchTime.now().uptimeNanoseconds, deep = tick % 20 == 0
        if tick % 4 == 0 {
            for (pid, end) in young {
                if let id = rule(for: pid) { young[pid] = nil; target(pid, id); look(for: 0.4) } else if fresh(pid) || now > end { young[pid] = nil }
            }
            if !hearing, tick % 8 == 0 { // nobody tells: find new processes the slow way
                var pids = [pid_t](repeating: 0, count: 4096)
                let n = Int(proc_listallpids(&pids, Int32(pids.count * 4))), list = Set(pids[0..<max(0, min(n, pids.count))])
                for pid in list.subtracting(listed) where pid > 1 { if let id = rule(for: pid) { if targets[pid] == nil { target(pid, id) } } else if !listed.isEmpty { wait(for: pid) } }
                for pid in listed.subtracting(list) { targets[pid] = nil }
                listed = list
            }
        }
        for (pid, t) in targets {
            let f = dh_scan(pid, deep)
            // Cut on every look: an app reconnects within milliseconds, so the number of channels alone doesn't show that there is a new one.
            if f.channels > 0 || deep && f.inet > 0 { cut(pid, t.app, count: Int(f.channels) > t.channels) }
            if Int(f.channels) != t.channels { targets[pid]?.channels = Int(f.channels) }
        }
        if deep { flush() }
        if hearing || rules.isEmpty, now > until { fast?.cancel(); fast = nil; targets = [:]; young = [:]; listed = []; flush() } // quiet again: back to sleep
    }
    private var listed = Set<pid_t>() // only used while no reports come in

    private func connection(_ d: NSDictionary, _ number: Int64) {
        guard !rules.isEmpty || !counted.isEmpty || asking || logging else { return }
        let real = (d["processID"] as? NSNumber)?.int32Value ?? 0, acting = (d["epid"] as? NSNumber)?.int32Value ?? 0
        if !counted.isEmpty { socket(d, number, [real, acting]) }
        let to = (d["remoteAddress"] as? Data).flatMap(Links.read), kind = (d["provider"] as? String ?? "").hasPrefix("TCP") ? "TCP" : "UDP"
        if logging, let to, to.1 != 0 { let who = acting > 1 ? acting : real; Journal.shared.saw(who, to.0, to.1, kind, stopped: rule(for: who) != nil) }
        guard !rules.isEmpty || asking else { return }
        for pid in Set([real, acting]) where pid > 1 {
            if let a = d["remoteAddress"] as? Data, Self.isLoopback(a) { continue }
            if rule(for: pid) == nil, !(to.map { $0.1 != 0 && $0.1 != 53 } ?? false && fresh(pid)) { wait(for: pid); continue } // a socket that goes nowhere is no reason to ask
            guard let id = rule(for: pid) else { continue }
            if held.contains(id), let to, to.1 != 0 { DispatchQueue.main.async { Ask.shared.place(id, "\(to.0), port \(to.1)") } }
            if targets[pid] == nil { targets[pid] = Target(app: id) }
            let tcp = (d["provider"] as? String ?? "").hasPrefix("TCP")
            cut(pid, id, count: tcp); look(for: 0.4)
            if let a = d["remoteAddress"] as? Data, let (host, port) = Links.read(a), port != 0 { DispatchQueue.main.async { Side.shared.stopped(pid, tcp ? "TCP" : "UDP", host, port) } }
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
        if count { pending[app, default: 0] += 1; if logging { Journal.shared.tried(pid) } }
    }
    private func flush() {
        guard !pending.isEmpty else { return }
        let p = pending; pending = [:]
        DispatchQueue.main.async {
            for (k, v) in p { self.stops[k, default: 0] += v; self.lastStop[k] = Date() }
            if Side.shared.watching { Side.shared.tell() }
        }
    }
    /// In the window: what the main program counted.
    func heard(_ s: [String: Int], _ l: [String: Date]) { stops = s; lastStop = l }
}

/// Listens to what the kernel writes down whenever a program connects, with Apple's own `log`. Costs nothing while nobody connects.
final class Reports {
    private var task: Process?, buffer = Data(), wanted = false, up = false, pause = 5.0, run = 0
    private var heard: (pid_t?) -> Void = { _ in }, state: (Bool) -> Void = { _ in }, joined: ([pid_t], Int, String) -> Void = { _, _, _ in }
    /// Only administrators may listen, so only they can have connections counted.
    static let allowed: Bool = { var g = [gid_t](repeating: 0, count: 64); let n = getgroups(64, &g); return n > 0 && g[0..<Int(n)].contains(80) }()
    private var queue = DispatchQueue.main
    // The kernel names the program behind every connection; the name service does so a little earlier, when the program looks up an address.
    static let filter = #"(process == "kernel" AND eventMessage CONTAINS "flow_entry_alloc") OR (process == "mDNSResponder" AND eventMessage CONTAINS[c] " start -- " AND eventMessage CONTAINS "client pid")"#

    /// Everything below happens on the queue given here. `heard` gets nil when some reports were lost.
    func start(on q: DispatchQueue, heard h: @escaping (pid_t?) -> Void, state s: @escaping (Bool) -> Void, joined j: @escaping ([pid_t], Int, String) -> Void) {
        queue = q; heard = h; state = s; joined = j; wanted = true
        if task == nil { listen() } else if up { s(true) }
    }
    func stop() { wanted = false; up = false; run += 1; task?.terminate(); task = nil }

    private func listen() {
        guard wanted, task == nil else { return }
        run += 1; buffer = Data()
        let t = Process(), out = Pipe(), mine = run
        t.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        t.arguments = ["stream", "--style", "compact", "--level", "default", "--predicate", Self.filter]
        t.standardOutput = out; t.standardError = out; t.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            self?.queue.async { if self?.run == mine { d.isEmpty ? self?.ended() : self?.feed(d) } }
        }
        do { try t.run(); task = t; ask(mine, 0) } catch { ended() }
    }
    /// `log` doesn't say when it has begun to listen. So have the name service look up this Mac itself, which stays inside the Mac, until that is reported.
    private func ask(_ mine: Int, _ n: Int) {
        guard run == mine, !up else { return }
        if n > 40 { ended(); return }
        var q: DNSServiceRef?
        if DNSServiceGetAddrInfo(&q, 0, UInt32.max, DNSServiceProtocol(kDNSServiceProtocol_IPv4), "localhost", { _, _, _, _, _, _, _, _ in }, nil) == kDNSServiceErr_NoError { DNSServiceRefDeallocate(q) }
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.ask(mine, n + 1) }
    }
    /// Only an administrator may listen, and macOS could end it. Until it works again the blocking goes on by looking all the time.
    private func ended() {
        run += 1; up = false; task?.terminate(); task = nil; state(false)
        queue.asyncAfter(deadline: .now() + pause) { [weak self] in self?.listen() }
        pause = min(pause * 2, 600)
    }
    private func feed(_ d: Data) {
        buffer.append(d)
        while let i = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...i)
            if line.contains("client pid: \(getpid()) ") { if !up { up = true; pause = 5; state(true) }
            } else if line.contains("flow_entry_alloc") || line.contains("client pid") { let p = Self.pids(line); p.forEach(heard); if line.contains("flow_entry_alloc") { joined(p, Self.port(line), line.contains("proto=0x11") ? "UDP" : "TCP") } } else if line.contains("dropped") { heard(nil) }
        }
    }
    /// "dst=<IPv4-redacted>.443," macOS hides the address here, but not the port.
    static func port(_ line: String) -> Int { line.range(of: ",dst=").flatMap { r in let s = line[r.upperBound...].prefix { $0 != "," }; return s.lastIndex(of: ".").flatMap { Int(s[s.index(after: $0)...]) } } ?? 0 }
    /// The programs a line may be about: "proc Name(50316) nx_port", or "proc com.apple.WebKit(50742)Name nx_port" for a helper working for Name.
    /// A name may hold a number in brackets too, so every one of them counts.
    static func pids(_ line: String) -> [pid_t] {
        if let r = line.range(of: "client pid: ") { return pid_t(line[r.upperBound...].prefix { $0.isNumber }).map { [$0] } ?? [] }
        guard line.contains("flow_entry_alloc"), let a = line.range(of: " proc "), let b = line.range(of: " nx_port", options: .backwards), a.upperBound < b.lowerBound else { return [] }
        return line[a.upperBound..<b.lowerBound].split(separator: "(").dropFirst().compactMap { p in p.firstIndex(of: ")").flatMap { pid_t(p[..<$0]) } }.filter { $0 > 1 }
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
        if Role.window { WindowSide.shared.send(.watching(true)) }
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
    func stop() { if Role.window, task != nil { WindowSide.shared.send(.watching(false)) }; task?.terminate(); task = nil; found = [:]; bytes = [:]; who = [:]; owner = [:]; buffer = Data(); links = []; apps = [:] }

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
        let p = Store.shared.now, off = p.netOn ? Set(p.cut().map(\.id)) : [], now = Date()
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
