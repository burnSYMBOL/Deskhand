import AppKit

/// Finds what belongs to an app all over the Mac, so it can go with it. Only ever moves things to the Trash.
enum Uninstall {
    struct App: Identifiable, Hashable {
        var url: URL, name: String, bundleID: String, used: Date? = nil
        var id: String { url.path }
        var names: Set<String> = []
    }
    struct Piece: Identifiable, Hashable { var url: URL, size: Int64?, sure: Bool; var id: String { url.path } }

    // MARK: Apps

    static func apps(in dirs: [URL] = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]) -> [App] {
        var out: [App] = []
        func look(_ d: URL, _ deep: Int) {
            for u in (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? [] {
                if u.pathExtension == "app" { if let a = app(u) { out.append(a) } }
                else if deep > 0, let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]), v.isDirectory == true, v.isSymbolicLink != true { look(u, deep - 1) }
            }
        }
        dirs.forEach { look($0, 2) }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    /// Nil for apps that are part of macOS and for Deskhand itself.
    static func app(_ u: URL) -> App? {
        let real = u.resolvingSymlinksInPath()
        guard u.pathExtension == "app", !real.path.hasPrefix("/System/"), let i = NSDictionary(contentsOf: real.appendingPathComponent("Contents/Info.plist")) ?? NSDictionary(contentsOf: real.appendingPathComponent("Info.plist")) else { return nil }
        let id = i["CFBundleIdentifier"] as? String ?? ""
        guard id != "com.deskhand.Deskhand", !(id.hasPrefix("com.apple.") && ["com.apple.Safari"].contains(id)) else { return nil }
        let file = u.deletingPathExtension().lastPathComponent
        var a = App(url: u, name: file, bundleID: id, used: NSMetadataItem(url: u)?.value(forAttribute: "kMDItemLastUsedDate") as? Date)
        a.names = Set([file, i["CFBundleName"] as? String, i["CFBundleDisplayName"] as? String, i["CFBundleExecutable"] as? String].compactMap { $0?.lowercased() }.filter { $0.count >= 4 })
        return a
    }

    // MARK: Leftovers

    enum Fit { case sure, likely }
    /// Folder names too general to belong to one app, even if an app is called that.
    static let common: Set<String> = ["apple", "google", "microsoft", "adobe", "mozilla", "caches", "logs", "data", "support", "common", "shared", "temp", "updates", "update", "crash reports", "crashreporter", "electron", "launcher", "helper", "agent", "music", "photos", "mail", "notes", "calendar", "preferences", "desktop"]
    /// Whether something with this file name belongs to the app. `others` are the bundle IDs of the other apps on this Mac.
    static func fits(_ file: String, _ a: App, others: Set<String> = [], otherNames: Set<String> = []) -> Fit? {
        var n = file.lowercased(); let id = a.bundleID.lowercased()
        for e in [".plist", ".savedstate", ".binarycookies", ".bom", ".lockfile", ".sfl3", ".sfl4", ".sfl2", ".prefpane", ".appex"] where n.hasSuffix(e) { n = String(n.dropLast(e.count)) }
        if id.split(separator: ".").count >= 2 {
            func owns(_ i: String) -> Bool { n == i || n.hasPrefix(i + ".") || n.hasPrefix(i + "-") || n.hasPrefix(i + "_") }
            func inside(_ i: String) -> Bool { owns(i) || n.range(of: "." + i, options: []).map { r in r.upperBound == n.endIndex || ".-_".contains(n[r.upperBound]) } ?? false } // "TEAM1234.com.maker.app" and "group.com.maker.app"
            if inside(id) { return others.contains { $0.count > id.count && $0.hasPrefix(id) && inside($0) } ? nil : .sure } // com.maker.app.beta may be another app
        }
        return a.names.contains(n) && !common.contains(n) && !otherNames.contains(n) ? .likely : nil
    }

    static func places(home h: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let mine = ["Application Support", "Caches", "Containers", "Group Containers", "Application Scripts", "Preferences", "Preferences/ByHost", "Logs", "Logs/DiagnosticReports", "Saved Application State", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents", "Internet Plug-Ins", "PreferencePanes", "QuickLook", "Services", "Screen Savers", "Input Methods", "Audio/Plug-Ins/HAL", "Application Support/CrashReporter", "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"].map { h.appendingPathComponent("Library/" + $0) }
        let all = ["Application Support", "Caches", "Preferences", "Logs", "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools", "Internet Plug-Ins", "PreferencePanes", "QuickLook", "Screen Savers", "Audio/Plug-Ins/HAL", "Extensions"].map { URL(fileURLWithPath: "/Library/" + $0) }
        return mine + all + [URL(fileURLWithPath: "/Users/Shared")]
    }
    static func leftovers(of a: App, among all: [App], in dirs: [URL] = places()) -> [Piece] {
        let others = Set(all.filter { $0.id != a.id }.map { $0.bundleID.lowercased() }.filter { !$0.isEmpty && $0 != a.bundleID.lowercased() }), otherNames = all.filter { $0.id != a.id }.reduce(into: Set<String>()) { $0.formUnion($1.names) }
        let twin = !a.bundleID.isEmpty && all.contains { $0.id != a.id && $0.bundleID.lowercased() == a.bundleID.lowercased() } // another copy stays, and these files are its own as well
        let maker = a.bundleID.lowercased().split(separator: ".").dropFirst().first.map(String.init) ?? ""
        let last = a.bundleID.lowercased().split(separator: ".").last.map(String.init) ?? ""
        var out: [Piece] = [], had = Set([a.url.path])
        func add(_ u: URL, _ f: Fit) { if had.insert(u.path).inserted { out.append(Piece(url: u, size: size(u), sure: f == .sure && !twin)) } }
        for d in dirs {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? [] where !f.hasPrefix(".") {
                let u = d.appendingPathComponent(f)
                if let fit = fits(f, a, others: others, otherNames: otherNames) { add(u, fit); continue }
                // "Google/Chrome": the maker's folder stays, the app's part of it goes.
                if maker.count >= 3, f.lowercased() == maker, ["Application Support", "Caches", "Logs"].contains(d.lastPathComponent) {
                    for g in (try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? [] {
                        let k = g.lowercased(); if (k == last && last.count >= 4 || a.names.contains(k) || a.names.contains(maker + " " + k)) && !common.contains(k) { add(u.appendingPathComponent(g), .sure) }
                    }
                }
                // A job that starts something inside the app is useless without it.
                if d.lastPathComponent.hasPrefix("Launch"), f.hasSuffix(".plist"), let j = NSDictionary(contentsOf: u), ([j["Program"] as? String] + (j["ProgramArguments"] as? [String] ?? [])).contains(where: { $0?.hasPrefix(a.url.path + "/") == true }) { add(u, .sure) }
            }
        }
        return out.sorted { ($0.sure ? 0 : 1, $0.url.path) < ($1.sure ? 0 : 1, $1.url.path) }
    }
    /// What it takes up on the disk. Nil for places macOS guards, because looking inside would bring up a question.
    static func size(_ u: URL) -> Int64? {
        if (u.path.contains("/Library/Containers/") || u.path.contains("/Library/Group Containers/")) && !fullAccess { return nil }
        var total: Int64 = 0; let k: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let v = try? u.resourceValues(forKeys: k), v.isRegularFile == true { return Int64(v.totalFileAllocatedSize ?? 0) }
        guard let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(k)) else { return 0 }
        for case let f as URL in e { if Task.isCancelled { return nil }; if let v = try? f.resourceValues(forKeys: k), v.isRegularFile == true { total += Int64(v.totalFileAllocatedSize ?? 0) } }
        return total
    }
    /// Full Disk Access, which the sandbox folders of other apps need. macOS has no way to ask, only to try.
    static var fullAccess: Bool { let f = open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path, O_RDONLY); if f >= 0 { close(f) }; return f >= 0 }

    // MARK: Removing

    struct Done { var name: String, moved: [(from: URL, to: URL)] = [], left: [URL] = []; var trouble: String? = nil }
    static func running(_ a: App) -> [NSRunningApplication] { NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL.path == a.url.standardizedFileURL.path } }

    /// Moves everything to the Trash, with one password for all that belongs to the system.
    static func remove(_ a: App, _ pieces: [URL], ask: ([String], String) -> String? = { Admin.run($0, why: $1) }) -> Done {
        var d = Done(name: a.name), locked: [URL] = []
        for u in pieces where u.path.contains("/LaunchAgents/") { Launch.ctl("bootout", "gui/\(getuid())/\(label(u))") }
        for u in [a.url] + pieces {
            guard allowed(u, a) else { d.left.append(u); continue }
            var to: NSURL?
            do { try FileManager.default.trashItem(at: u, resultingItemURL: &to); if let t = to as URL? { d.moved.append((u, t)) } } catch { if FileManager.default.fileExists(atPath: u.path) { locked.append(u) } }
        }
        guard !locked.isEmpty else { return d }
        let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"); var plan: [(from: URL, to: URL)] = [], cmds: [String] = []
        for u in locked {
            let t = free(u.lastPathComponent, in: bin, taken: Set(plan.map(\.to.path))); plan.append((u, t))
            if u.path.hasPrefix("/Library/LaunchDaemons/") { cmds.append("/bin/launchctl bootout system/\(Admin.quote(label(u))) 2>/dev/null") }
            cmds.append("/bin/mv -n \(Admin.quote(u.path)) \(Admin.quote(t.path)) && /usr/sbin/chown -R \(getuid()) \(Admin.quote(t.path))")
        }
        let no = ask(cmds, "Deskhand wants to move \(a.name) and its files to the Trash.")
        for p in plan { if FileManager.default.fileExists(atPath: p.from.path) { d.left.append(p.from) } else { d.moved.append(p) } }
        if !d.left.isEmpty { d.trouble = no }
        return d
    }
    private static func label(_ u: URL) -> String { NSDictionary(contentsOf: u)?["Label"] as? String ?? u.deletingPathExtension().lastPathComponent }
    static func free(_ n: String, in dir: URL, taken: Set<String> = []) -> URL {
        var t = dir.appendingPathComponent(n), i = 2; let e = (n as NSString).pathExtension, b = (n as NSString).deletingPathExtension
        while FileManager.default.fileExists(atPath: t.path) || taken.contains(t.path) { t = dir.appendingPathComponent("\(b) \(i)" + (e.isEmpty ? "" : "." + e)); i += 1 }
        return t
    }
    /// The last word on what may be moved: the app itself, or something directly inside one of the known places. Never such a place itself.
    static func allowed(_ u: URL, _ a: App, places p: [URL] = places()) -> Bool {
        let path = u.standardizedFileURL.path
        if path == a.url.standardizedFileURL.path { return !path.hasPrefix("/System/") }
        guard !u.pathComponents.contains(".."), !p.contains(where: { $0.path == path }) else { return false }
        return p.contains { path.hasPrefix($0.path + "/") && path.dropFirst($0.path.count + 1).split(separator: "/").count <= 2 }
    }
    /// Puts everything back where it was. What couldn't go back stays in the Trash.
    static func undo(_ d: Done) -> [URL] {
        var stuck: [(from: URL, to: URL)] = []
        for m in d.moved { do { try FileManager.default.moveItem(at: m.to, to: m.from) } catch { stuck.append(m) } }
        let there = stuck.filter { FileManager.default.fileExists(atPath: $0.to.path) && !FileManager.default.fileExists(atPath: $0.from.path) }
        if !there.isEmpty { _ = Admin.run(there.map { "/bin/mv -n \(Admin.quote($0.to.path)) \(Admin.quote($0.from.path))" + ($0.from.path.hasPrefix("/Library/") ? " && /usr/sbin/chown -R root:wheel \(Admin.quote($0.from.path))" : "") }, why: "Deskhand wants to put \(d.name) back.") }
        return d.moved.map(\.from).filter { !FileManager.default.fileExists(atPath: $0.path) }
    }
}
