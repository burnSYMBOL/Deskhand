import AppKit
import CryptoKit

/// A version of Deskhand on GitHub.
struct Release: Equatable {
    var version: String, page: URL, file: URL, size: Int, sha: String
    static let home = "https://github.com/burnSYMBOL/Deskhand/releases/"

    static func newer(_ a: String, than b: String) -> Bool {
        func n(_ s: String) -> [Int] { let l = s.split(separator: ".").map { Int($0) ?? 0 }; return l + Array(repeating: 0, count: max(0, 4 - l.count)) }
        return n(b).lexicographicallyPrecedes(n(a))
    }
    /// What GitHub says about the latest one. Only takes a file from Deskhand's own page there, and only with its fingerprint.
    static func read(_ d: Data) -> Release? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let tag = o["tag_name"] as? String, let all = o["assets"] as? [[String: Any]],
              let a = all.first(where: { ($0["name"] as? String ?? "").hasSuffix("-mac-apple-silicon.dmg") }),
              let u = a["browser_download_url"] as? String, u.hasPrefix(home + "download/"), let file = URL(string: u), let size = a["size"] as? Int, (1...200_000_000).contains(size),
              let sha = a["digest"] as? String, sha.hasPrefix("sha256:"), sha.count == 71 else { return nil }
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard v.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil, let page = URL(string: home + "tag/" + tag) else { return nil }
        return Release(version: v, page: page, file: file, size: size, sha: String(sha.dropFirst(7)))
    }
}

/// Looks for a new version when the user asks, and only then. Lives in the window, so none of it is in memory at other times.
final class Updater: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = Updater()
    enum Step: Equatable { case idle, looking, newest, found(Release), loading(Release, Double), placing(Release), failed(String, Release?) }
    @Published private(set) var step = Step.idle
    func fake(_ s: Step) { step = s }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private lazy var net = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 20; return URLSession(configuration: c, delegate: self, delegateQueue: .main) }()
    var busy: Bool { switch step { case .looking, .loading, .placing: true; default: false } }

    func look() {
        guard !busy else { return }
        step = .looking
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/burnSYMBOL/Deskhand/releases/latest")!); r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        net.dataTask(with: r) { [self] d, a, e in
            if e != nil { step = .failed("GitHub can't be reached. Is this Mac online?", nil); return }
            guard (a as? HTTPURLResponse)?.statusCode == 200, let d, let new = Release.read(d) else { step = .failed("GitHub gave no usable answer. Try again later.", nil); return }
            step = Release.newer(new.version, than: Self.version) ? .found(new) : .newest
        }.resume()
    }

    private var wanted: Release?
    func get(_ r: Release) {
        guard !busy else { return }
        guard Self.rule != nil, Bundle.main.bundleURL.pathExtension == "app", !Bundle.main.bundlePath.contains("/AppTranslocation/"), !Bundle.main.bundlePath.hasPrefix("/Volumes/") else {
            step = .failed("This copy can't update itself. Download the new one and drag it to Applications.", r); return
        }
        wanted = r; step = .loading(r, 0); net.downloadTask(with: r.file).resume()
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite: Int64) {
        guard let r = wanted, case .loading = step else { return }
        if n > Int64(r.size) { t.cancel() } else { step = .loading(r, Double(n) / Double(r.size)) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if e != nil, let r = wanted, case .loading = step { step = .failed("The download stopped halfway.", r) } }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        guard let r = wanted, (t.response as? HTTPURLResponse)?.statusCode == 200 else { step = .failed("The download didn't work.", wanted); return }
        let dmg = FileManager.default.temporaryDirectory.appendingPathComponent("deskhand-\(UUID().uuidString).dmg")
        do { try FileManager.default.moveItem(at: u, to: dmg) } catch { step = .failed("There is no room for the download.", r); return }
        step = .placing(r)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            defer { try? FileManager.default.removeItem(at: dmg) }
            do { try Self.install(dmg, r, over: Bundle.main.bundleURL); DispatchQueue.main.async { WindowSide.shared.send(.restart) } }
            catch { let t = (error as? Trouble)?.text ?? "The new version could not be put in place."; DispatchQueue.main.async { self.step = .failed(t, r) } }
        }
    }

    // MARK: Putting it in place

    struct Trouble: Error { let text: String }
    /// What a new version has to fulfill: signed with the same certificate as this one. Nil for copies that aren't signed with one.
    static let rule: SecRequirement? = {
        var me: SecStaticCode?, r: SecRequirement?, t: CFString?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &me) == errSecSuccess, let me, SecCodeCopyDesignatedRequirement(me, [], &r) == errSecSuccess, let r,
              SecRequirementCopyString(r, [], &t) == errSecSuccess, let s = t as String?, s.contains("certificate leaf"), !s.contains("cdhash") else { return nil }
        return r
    }()
    static func genuine(_ app: URL, _ rule: SecRequirement) -> Bool {
        var c: SecStaticCode?
        return SecStaticCodeCreateWithPath(app as CFURL, [], &c) == errSecSuccess && c.map { SecStaticCodeCheckValidity($0, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule) == errSecSuccess } == true
    }
    static func print(of u: URL) -> String? { (try? Data(contentsOf: u, options: .mappedIfSafe)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } }
    @discardableResult private static func run(_ tool: String, _ a: [String]) -> Bool {
        let t = Process(); t.executableURL = URL(fileURLWithPath: tool); t.arguments = a; t.standardInput = FileHandle.nullDevice; t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice
        do { try t.run() } catch { return false }; t.waitUntilExit(); return t.terminationStatus == 0
    }
    /// Checks the download, then swaps the app for the one inside. The old one goes to the Trash. Whatever goes wrong, a working app stays where it was.
    static func install(_ dmg: URL, _ r: Release, over app: URL, rule: SecRequirement? = Updater.rule) throws {
        let fm = FileManager.default
        guard print(of: dmg) == r.sha else { throw Trouble(text: "The download was damaged on its way, so it wasn't used.") }
        guard let rule else { throw Trouble(text: "This copy can't update itself. Download the new one and drag it to Applications.") }
        guard fm.isWritableFile(atPath: app.deletingLastPathComponent().path), let near = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) else {
            throw Trouble(text: "Deskhand may not change the folder it is in. Download the new version and drag it there yourself.")
        }
        defer { try? fm.removeItem(at: near) }
        let disk = near.appendingPathComponent("disk"), new = near.appendingPathComponent("Deskhand.app"), old = near.appendingPathComponent("old/Deskhand.app")
        try fm.createDirectory(at: disk, withIntermediateDirectories: true); try fm.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disk.path]) else { throw Trouble(text: "The download can't be opened.") }
        let copied = run("/usr/bin/ditto", [disk.appendingPathComponent("Deskhand.app").path, new.path])
        if !run("/usr/bin/hdiutil", ["detach", disk.path]) { run("/usr/bin/hdiutil", ["detach", disk.path, "-force"]) }
        guard copied, genuine(new, rule) else { throw Trouble(text: "The download isn't signed by Deskhand's maker, so it wasn't used.") }
        let v = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        guard v == r.version else { throw Trouble(text: "The download holds another version than it says, so it wasn't used.") }
        do { try fm.moveItem(at: app, to: old) } catch { throw Trouble(text: "macOS didn't let Deskhand replace itself. Download the new version and drag it to Applications.") }
        do { try fm.moveItem(at: new, to: app) } catch { try fm.moveItem(at: old, to: app); throw Trouble(text: "The new version could not be put in place, so the old one stays.") }
        try? fm.trashItem(at: old, resultingItemURL: nil)
    }
    /// Opens Deskhand again once this one has ended.
    static func startAgain() {
        let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/sh")
        t.arguments = ["-c", "for i in $(seq 200); do kill -0 $0 2>/dev/null || break; sleep 0.1; done; exec /usr/bin/open \"$1\" --args --updated", "\(getpid())", Bundle.main.bundlePath]
        t.standardInput = FileHandle.nullDevice; t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice; try? t.run()
    }
}
