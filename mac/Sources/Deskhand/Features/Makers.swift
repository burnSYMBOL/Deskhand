import Foundation

/// Remembers who made the programs that may go online, on this Mac only. A program that is suddenly made by someone else, or by nobody known, has to be answered for again.
enum Makers {
    struct Seen: Codable, Equatable { var key: String, name: String, stamp: String }
    enum Verdict: Equatable { case fine, changed(from: String) }
    private static let lock = NSLock()
    private static var all: [String: Seen] = Store.defaults.data(forKey: "makers").flatMap { try? JSONDecoder().decode([String: Seen].self, from: $0) } ?? [:]

    /// Changes whenever the file does. When a file was last changed can be faked, but not when macOS noted that.
    static func stamp(_ path: String) -> String {
        var s = stat(); let p = path.hasSuffix(".app") ? Bundle(path: path)?.executablePath ?? path : path
        return stat(p, &s) == 0 ? "\(s.st_ino).\(s.st_ctimespec.tv_sec).\(s.st_ctimespec.tv_nsec).\(s.st_size)" : ""
    }
    /// A program that never had a known maker can't lose it, and one that gets a maker is no reason to worry.
    static func judge(_ had: Seen?, _ now: Seen) -> Verdict { guard let had, had.key != "", had.key != now.key else { return .fine }; return .changed(from: had.name) }

    static func has(_ path: String) -> Seen? { lock.lock(); defer { lock.unlock() }; return all[path] }
    /// Reads the signature from disk.
    static func look(_ path: String, _ stamp: String) -> Seen { let (m, key) = Maker.read(path); return Seen(key: key, name: m.text, stamp: stamp) }
    static func keep(_ path: String, _ s: Seen) {
        lock.lock(); all[path] = s; let d = try? JSONEncoder().encode(all); lock.unlock()
        if let d { Store.defaults.set(d, forKey: "makers") }
    }
    /// The user said yes to it as it is now.
    static func accept(_ path: String, _ then: @escaping () -> Void = {}) { DispatchQueue.global(qos: .userInitiated).async { keep(path, look(path, stamp(path))); then() } }
}
