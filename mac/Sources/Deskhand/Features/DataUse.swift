import CPriv
import Foundation

/// How much each app downloads and uploads, by day. macOS adds up every connection by itself and says the sums when it ends, so there is nothing to look at in between.
final class DataUse {
    static let shared = DataUse()
    struct Sum: Codable, Equatable { var name: String, path: String, down: UInt64, up: UInt64; var all: UInt64 { down + up } }
    typealias Days = [String: [String: Sum]] // day, then app
    static var file = Journal.file.deletingLastPathComponent().appendingPathComponent("data.json")
    static let keep = 60
    private let queue = DispatchQueue(label: "data")
    private var ear: UnsafeMutableRawPointer?, starting = false, days: Days = [:], dirty = false, saved = Date.distantPast
    private struct Link { var app: AppRef?, down: UInt64 = 0, up: UInt64 = 0 }
    private var links: [Int64: Link] = [:], who: [pid_t: AppRef] = [:]

    func update() {
        let on = Store.shared.now.dataOn
        queue.async { [self] in
            if on, ear == nil {
                days = Self.load(); links = [:]; who = [:]; starting = true // what was moved before counting began doesn't count
                ear = dh_data_start(queue, { [weak self] n, pid, name in self?.began(n, pid, name.map { String(cString: $0) } ?? "") }, { [weak self] n, d, u, over in self?.sum(n, d, u, over) })
                queue.asyncAfter(deadline: .now() + 1) { [self] in if let e = ear { dh_data_ask(e) { self.queue.async { self.starting = false } } } }
            } else if !on, ear != nil { ask { self.end() } }
        }
    }
    private func end() { if let ear { dh_data_stop(ear) }; ear = nil; links = [:]; save() }
    private func began(_ n: Int64, _ pid: pid_t, _ name: String) {
        var l = links[n] ?? Link(); if let a = who[pid] { l.app = a } else { let a = Owner.of(pid, name: name).app; l.app = a; if who.count > 400 { who = [:] }; who[pid] = a }; links[n] = l
    }
    private func sum(_ n: Int64, _ down: UInt64, _ up: UInt64, _ over: Bool) {
        guard var l = links[n] else { return } // stays on this Mac, or not introduced yet
        if !starting, let a = l.app, down > l.down || up > l.up { Self.add(&days, Self.day(Date()), a, down > l.down ? down - l.down : 0, up > l.up ? up - l.up : 0); dirty = true; if -saved.timeIntervalSinceNow > 600 { save() } }
        l.down = max(l.down, down); l.up = max(l.up, up); links[n] = over ? nil : l
    }
    static func day(_ d: Date) -> String { let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
    static func add(_ days: inout Days, _ day: String, _ a: AppRef, _ down: UInt64, _ up: UInt64) { days[day, default: [:]][a.id, default: Sum(name: a.name, path: a.path, down: 0, up: 0)].down += down; days[day]![a.id]!.up += up }
    /// Brings the sums up to now for connections that are still open.
    private func ask(_ then: @escaping () -> Void) { guard let e = ear else { then(); return }; var did = false; let once = { if !did { did = true; then() } }; dh_data_ask(e) { self.queue.async(execute: once) }; queue.asyncAfter(deadline: .now() + 1.5, execute: once) }
    /// The page is open and wants the latest.
    func refresh(_ done: @escaping () -> Void) { queue.async { self.ask { self.save(); DispatchQueue.main.async(execute: done) } } }
    func finish() { let s = DispatchSemaphore(value: 0); queue.async { self.ask { self.save(); s.signal() } }; _ = s.wait(timeout: .now() + 1) }
    func clear() { queue.async { self.days = [:]; self.dirty = false; try? FileManager.default.removeItem(at: Self.file) } }
    private func save() {
        guard dirty else { return }; dirty = false; saved = Date(); who = [:]; let old = Self.day(Date().addingTimeInterval(-Double(Self.keep) * 86400)); days = days.filter { $0.key >= old }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true); if let d = try? JSONEncoder().encode(days) { try? d.write(to: Self.file, options: .atomic) }
    }
    static func load() -> Days { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Days.self, from: $0) } ?? [:] }

    struct Row: Identifiable, Equatable { let app: AppRef; var down: UInt64, up: UInt64; var id: String { app.id }; var all: UInt64 { down + up } }
    /// The apps of the last days, the most first. 1 is today.
    static func rows(_ d: Days, last n: Int, now: Date = Date()) -> [Row] {
        let from = day(Calendar.current.date(byAdding: .day, value: 1 - n, to: now) ?? now); var r: [String: Row] = [:]
        for (k, apps) in d where k >= from { for (id, s) in apps { r[id, default: Row(app: AppRef(name: s.name, path: s.path, bundleID: id == s.path ? "" : id), down: 0, up: 0)].down += s.down; r[id]!.up += s.up } }
        return r.values.filter { $0.all > 0 }.sorted { ($0.all, $1.id) > ($1.all, $0.id) }
    }
    static func text(_ n: UInt64) -> String { n < 1000 ? "\(n) bytes" : ByteCountFormatter.string(fromByteCount: Int64(clamping: n), countStyle: .decimal) }
}
