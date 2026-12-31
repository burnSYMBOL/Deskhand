import AppKit

/// Lets a blocked app online for a while: until a moment, for a number of times it is opened, or for a number of connections.
struct Pass: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var app: String // the id of the app on the list of blocked ones
    var until: Date?, opens: Int?, links: Int?

    enum Kind: String, CaseIterable, Identifiable { case minutes, opens, links; var id: String { rawValue } }
    static func make(_ app: String, _ kind: Kind, _ n: Int, now: Date = Date()) -> Pass {
        let n = min(max(n, 1), 9999)
        switch kind {
        case .minutes: return Pass(app: app, until: now.addingTimeInterval(Double(n) * 60))
        case .opens: return Pass(app: app, opens: n)
        case .links: return Pass(app: app, links: n)
        }
    }
    /// What is left of it, in words. `used` is how many opens or connections there were.
    func text(used: Int, now: Date = Date()) -> String {
        func n(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }
        if let opens { let k = max(0, opens - used); return k == 0 ? "Until it quits" : "\(n(k, "open", "opens")) left" }
        if let links { let k = max(0, links - used); return k == 0 ? "No connections left" : "\(n(k, "connection", "connections")) left" }
        let s = max(0, until?.timeIntervalSince(now) ?? 0)
        if s < 60 { return "Online for \(n(Int(s.rounded(.up)), "second", "seconds"))" }
        let m = Int((s / 60).rounded(.up)); return m < 120 ? "Online for \(n(m, "minute", "minutes"))" : "Online for \(n(Int((s / 3600).rounded()), "hour", "hours"))"
    }
}

extension Prefs {
    func pass(_ app: String) -> Pass? { passes.first { $0.app == app } }
    /// The blocked apps that may not go online now. While Deskhand is closed only passes with a time count, because nobody counts the rest.
    func cut(closed: Bool = false, now: Date = Date()) -> [AppRef] {
        guard !passes.isEmpty else { return blocked }
        return blocked.filter { a in
            guard let p = pass(a.id) else { return true }
            if let u = p.until { return u <= now }
            return closed
        }
    }
    /// A new app that is held back until there is an answer.
    func waits(_ a: AppRef) -> Bool { askOn && netOn && !askKnown.contains(a.path) && !blocked.contains { $0.id == a.id } && !Newcomer.isApple(a.path) && a.path != Bundle.main.bundlePath }
    func isCut(_ a: AppRef) -> Bool { blocked.contains { $0.id == a.id } && pass(a.id) == nil }
    mutating func let_(_ p: Pass) { passes.removeAll { $0.app == p.app }; passes.append(p) }
    mutating func block(_ a: AppRef) { passes.removeAll { $0.app == a.id }; if !blocked.contains(where: { $0.id == a.id }) { blocked.append(a) } }
    mutating func free(_ a: AppRef) {
        passes.removeAll { $0.app == a.id }; blocked.removeAll { $0.id == a.id }
        if askOn, !askKnown.contains(a.path) { askKnown.append(a.path) } // that is a yes, so nobody has to ask any more
    }
}

/// Counts what each pass has used and blocks the app again when it is over. Sleeps until then. Main thread only.
final class Passes {
    static let shared = Passes()
    struct Use: Codable, Equatable { var n = 0; var pid: pid_t = 0 } // the process of the open that is counted last, 0 when it has quit
    private(set) var uses: [String: Use] = [:] { didSet { if uses != oldValue { save(); Side.shared.tell() } } }
    private var clock: DispatchSourceTimer?, over = Set<String>()
    var used: [String: Int] { uses.mapValues(\.n) }

    private func save() { if let d = try? JSONEncoder().encode(uses) { Store.defaults.set(d, forKey: "passUses") } }
    init() { if let d = Store.defaults.data(forKey: "passUses"), let u = try? JSONDecoder().decode([String: Use].self, from: d) { uses = u } }

    func update() {
        clock?.cancel(); clock = nil
        let p = Store.shared.p
        let now = Date(), gone = p.passes.filter { x in over.contains(x.id) || !p.blocked.contains { $0.id == x.app } || x.until.map { $0 <= now } == true }
        if !gone.isEmpty { end(gone.map(\.id)); return } // that changes the settings, which leads back here
        uses = uses.filter { k, _ in p.passes.contains { $0.id == k } }
        apps()
        // Counted by the clock on the wall, so time asleep counts too.
        if let next = Store.shared.p.passes.compactMap(\.until).min() {
            let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(wallDeadline: .now() + max(0.05, next.timeIntervalSinceNow), leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in self?.update() }; clock = t; t.resume()
        }
    }
    /// Later, because the settings may be in the middle of a change.
    private func end(_ ids: [String]) { ids.forEach { over.insert($0) }; DispatchQueue.main.async { [self] in Store.shared.p.passes.removeAll { over.contains($0.id) } } }

    /// Apps were opened or quit. An open lasts until the app quits, so the last one isn't cut short.
    func apps() {
        let list = Store.shared.p.passes.filter { $0.opens != nil }
        guard !list.isEmpty else { return }
        let running = NSWorkspace.shared.runningApplications
        for p in list {
            let ref = Store.shared.p.blocked.first { $0.id == p.app }
            let pids = running.filter { a in !a.isTerminated && ref?.matches(id: a.bundleIdentifier, path: a.bundleURL?.path) == true }.map(\.processIdentifier)
            let next = Self.step(uses[p.id] ?? Use(), pids)
            uses[p.id] = next
            if next.pid == 0, next.n >= p.opens! { end([p.id]) }
        }
    }
    /// What the count becomes when these are the processes the app has now.
    static func step(_ u: Use, _ pids: [pid_t]) -> Use {
        if pids.contains(u.pid) { return u }
        guard let new = pids.first else { return Use(n: u.n, pid: 0) }
        return Use(n: u.n + 1, pid: new)
    }
    /// The app made a connection. The one after the last allowed one ends the pass.
    func connected(_ app: String, _ count: Int = 1) {
        guard let p = Store.shared.p.pass(app), let most = p.links else { return }
        var u = uses[p.id] ?? Use(); u.n += count; uses[p.id] = u
        if u.n > most { end([p.id]) }
    }
    /// Nobody can count connections any more, so better block than let everything through.
    func lost() { let ids = Store.shared.p.passes.filter { $0.links != nil }.map(\.id); if !ids.isEmpty { end(ids) } }
}
