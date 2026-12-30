import AppKit
import ServiceManagement

/// Things macOS starts by itself, other than its own: programs at login, and services in the background.
enum Launch {
    struct Job: Identifiable, Equatable {
        var label: String, plist: URL, program: String, service: Bool // a service runs for the whole Mac, as root
        var on = true, pid: Int32?, atStart = true
        var id: String { plist.path }
        /// The app it came with, if it is inside one.
        var app: URL? { program.range(of: ".app/").map { URL(fileURLWithPath: String(program[..<$0.lowerBound]) + ".app") } }
        var missing: Bool { program.hasPrefix("/") && !FileManager.default.fileExists(atPath: program) }
    }
    static func job(_ u: URL, _ d: NSDictionary, service: Bool) -> Job? {
        guard let l = d["Label"] as? String, !l.isEmpty else { return nil }
        let p = d["Program"] as? String ?? (d["ProgramArguments"] as? [String])?.first ?? (d["BundleProgram"] as? String) ?? ""
        let keep = d["KeepAlive"], always = (keep as? Bool) ?? (keep != nil)
        return Job(label: l, plist: u, program: p, service: service, atStart: d["RunAtLoad"] as? Bool ?? false || always || d["StartInterval"] != nil || d["StartCalendarInterval"] != nil)
    }
    /// What their files say, without asking whether they run.
    static func files(service: Bool) -> [Job] {
        let dirs = service ? [URL(fileURLWithPath: "/Library/LaunchDaemons")] : [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents")]
        return dirs.flatMap { d in ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "plist" } }
            .compactMap { u in NSDictionary(contentsOf: u).flatMap { job(u, $0, service: service) } }
    }
    static func jobs(service: Bool) -> [Job] {
        let home = service ? "system" : "gui/\(getuid())", off = disabled(out("print-disabled", home)), pids = running(out("print", home))
        return files(service: service)
            .filter { !$0.label.hasPrefix("com.deskhand.") }
            .map { var j = $0; j.on = !off.contains(j.label); j.pid = pids[j.label]; return j }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }
    /// From `launchctl print-disabled`: lines like  "com.maker.agent" => disabled
    static func disabled(_ t: String) -> Set<String> {
        Set(t.split(separator: "\n").compactMap { l in
            let p = l.components(separatedBy: "=>"); guard p.count == 2, ["disabled", "true"].contains(p[1].trimmingCharacters(in: .whitespaces)) else { return nil }
            return p[0].trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
        })
    }
    /// From the "services" part of `launchctl print`: pid, last exit code, label.
    static func running(_ t: String) -> [String: Int32] {
        var r: [String: Int32] = [:], on = false
        for l in t.split(separator: "\n") {
            let s = l.trimmingCharacters(in: .whitespaces)
            if s == "services = {" { on = true; continue }; if on, s == "}" { break }
            let w = s.split(whereSeparator: \.isWhitespace); if on, w.count >= 3, let p = Int32(w[0]), p > 0 { r[String(w[w.count - 1])] = p }
        }
        return r
    }
    static func out(_ a: String...) -> String {
        let t = Process(), o = Pipe(); t.executableURL = URL(fileURLWithPath: "/bin/launchctl"); t.arguments = a; t.standardOutput = o; t.standardError = FileHandle.nullDevice
        do { try t.run() } catch { return "" }
        let d = o.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit(); return String(decoding: d, as: UTF8.self)
    }
    @discardableResult static func ctl(_ a: String...) -> Int32 {
        let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/launchctl"); t.arguments = a; t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice
        do { try t.run() } catch { return -1 }; t.waitUntilExit(); return t.terminationStatus
    }
    /// Off means off for good, also after a restart. The file itself is never touched, so it can always be turned on again.
    static func commands(_ j: Job, on: Bool) -> [[String]] {
        let home = j.service ? "system" : "gui/\(getuid())"
        return on ? [["enable", "\(home)/\(j.label)"], ["bootstrap", home, j.plist.path]] : [["disable", "\(home)/\(j.label)"], ["bootout", "\(home)/\(j.label)"]]
    }
    static func lines(_ j: Job, on: Bool) -> [String] { commands(j, on: on).map { "/bin/launchctl " + $0.map(Admin.quote).joined(separator: " ") + " 2>/dev/null" } + ["true"] }
    static func set(_ j: Job, on: Bool) -> String? {
        let c = commands(j, on: on)
        if j.service { return Admin.run(lines(j, on: on), why: "Deskhand wants to turn \(on ? "on" : "off") the service \(j.label).") }
        for (i, x) in c.enumerated() { let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/launchctl"); t.arguments = x; t.standardError = FileHandle.nullDevice; try? t.run(); t.waitUntilExit(); if i == 0, t.terminationStatus != 0 { return "macOS didn't allow that." } }
        return nil
    }
}

/// What is running, read only while the page is open.
enum Running {
    struct Proc: Identifiable, Equatable {
        var pid: Int32, uid: UInt32, cpu: Double, memory: Int64, path: String
        var id: Int32 { pid }
        var app: String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }
        var name: String { (path as NSString).lastPathComponent }
        var system: Bool { uid != getuid() || app == nil && ["/System/", "/usr/libexec/", "/usr/sbin/"].contains { path.hasPrefix($0) } || path.hasPrefix("/System/Library/") }
    }
    /// An app with all its helpers, or a single program.
    struct Group: Identifiable, Equatable {
        var id: String, name: String, path: String, procs: [Proc]
        var cpu: Double { procs.reduce(0) { $0 + $1.cpu } }
        var memory: Int64 { procs.reduce(0) { $0 + $1.memory } }
        var system: Bool { procs.allSatisfy(\.system) }
        /// Finder and the Dock come back by themselves, but the login window or another person's programs are not to be touched.
        var mayQuit: Bool { !system && !procs.contains { $0.pid == getpid() } && !path.contains("/Deskhand.app") }
    }
    static func read() -> [Group] {
        let t = Process(), o = Pipe(); t.executableURL = URL(fileURLWithPath: "/bin/ps"); t.arguments = ["-axo", "pid=,uid=,%cpu=,rss=,comm="]; t.environment = ["LC_ALL": "C"]; t.standardOutput = o
        do { try t.run() } catch { return [] }
        let d = o.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit()
        var b = [CChar](repeating: 0, count: 4096) // ps leaves the folder out for many
        return groups(parse(String(decoding: d, as: UTF8.self)).filter { $0.pid != t.processIdentifier }.map { var p = $0; if proc_pidpath(p.pid, &b, 4096) > 0 { p.path = String(cString: b) }; return p })
    }
    static func parse(_ t: String) -> [Proc] {
        t.split(separator: "\n").compactMap { l in
            let w = l.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0 == " " })
            guard w.count == 5, let p = Int32(w[0]), let u = UInt32(w[1]), let c = Double(w[2]), let m = Int64(w[3]) else { return nil }
            return Proc(pid: p, uid: u, cpu: c, memory: m * 1024, path: w[4].trimmingCharacters(in: .whitespaces))
        }
    }
    static func groups(_ l: [Proc]) -> [Group] {
        Dictionary(grouping: l) { $0.app ?? "\($0.pid)" }.map { k, v in
            let a = v[0].app; return Group(id: k, name: a.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? v[0].name, path: a ?? v[0].path, procs: v)
        }
    }
    static func quit(_ g: Group, force: Bool) {
        guard g.mayQuit else { return }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == g.path }
        if !apps.isEmpty, !force { apps.forEach { $0.terminate() }; return } // it may still ask about unsaved work
        for p in g.procs where !p.system { kill(p.pid, force ? SIGKILL : SIGTERM) }
    }
}
