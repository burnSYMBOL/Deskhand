import CPriv
import Foundation

/// Keeps blocking apps while Deskhand is closed. A copy of this program without any window, started by macOS at login, waits until
/// Deskhand is not running (or has crashed) and then does the blocking itself. A lock file says whose turn it is, so waiting costs nothing.
enum Guard {
    static let label = "com.deskhand.blocking", notice = "com.deskhand.blocking.handover"
    static let plist = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    private static let queue = DispatchQueue(label: "guard")
    private static var held: Int32 = -1

    private static func openLock() -> Int32 {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Deskhand")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return open(dir.appendingPathComponent("blocking.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    }

    // ---- In the background copy ----

    static func run() -> Never {
        let handover = DispatchSemaphore(value: 0)
        var token: Int32 = 0
        notify_register_dispatch(notice, &token, DispatchQueue(label: "handover")) { _ in handover.signal() }
        Thread.detachNewThread {
            let fd = openLock()
            guard fd >= 0 else { exit(1) }
            while true {
                while flock(fd, LOCK_EX) != 0 {} // waits here for as long as Deskhand is open
                while handover.wait(timeout: .now()) == .success {}
                Store.shared.reload(); Firewall.closed = true
                repeat { Firewall.shared.update() } while !Self.over(handover) // again whenever an app's time online is up
                Firewall.shared.stop()
                flock(fd, LOCK_UN)
                Thread.sleep(forTimeInterval: 1) // Deskhand takes it now
            }
        }
        dispatchMain()
    }

    /// Waits for Deskhand to come back. False when an app has to be blocked again first.
    private static func over(_ handover: DispatchSemaphore) -> Bool {
        let now = Date(), p = Store.shared.now
        guard let next = p.passes.compactMap(\.until).filter({ $0 > now }).min() else { handover.wait(); return true }
        return handover.wait(wallTimeout: .now() + next.timeIntervalSince(now) + 0.05) == .success
    }

    // ---- In Deskhand ----

    /// Takes over the blocking for as long as this process lives. Its own blocking is already on by now, so there is no gap.
    static func takeOver() {
        Thread.detachNewThread {
            let fd = openLock()
            guard fd >= 0 else { return }
            while flock(fd, LOCK_EX | LOCK_NB) != 0 { notify_post(notice); usleep(100_000) }
            held = fd
            queue.async { sync(restart: true) }
        }
    }

    /// Whether this copy of Deskhand is somewhere it will still be tomorrow, not on a disk image.
    static var settled: Bool { let p = Bundle.main.bundlePath; return p.hasSuffix(".app") && !p.hasPrefix("/Volumes/") && !p.contains("/AppTranslocation/") }
    static func update() { queue.async { sync(restart: false) } }

    /// There is a background copy only while there is something to block.
    private static func sync(restart: Bool) {
        if Store.defaults != UserDefaults.standard { return } // the checks have settings of their own and must leave the real copy alone
        let p = Store.shared.now, home = "gui/\(getuid())"
        guard p.netStays, p.netOn, !p.blocked.isEmpty, settled, let exe = Bundle.main.executablePath else {
            if FileManager.default.fileExists(atPath: plist.path) { launchctl("bootout", "\(home)/\(label)"); try? FileManager.default.removeItem(at: plist) }
            return
        }
        let want: [String: Any] = [
            "Label": label, "ProgramArguments": [exe, "--guard"], "RunAtLoad": true, "ProcessType": "Interactive", "LimitLoadToSessionType": "Aqua",
            "KeepAlive": ["PathState": [exe: true]], "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier ?? ""], // ends by itself when the app is thrown away
        ]
        if let old = NSDictionary(contentsOf: plist), old.isEqual(to: want) {
            if restart { launchctl("kickstart", "-k", "\(home)/\(label)") } // so an updated Deskhand never leaves an old copy running
            if launchctl("print", "\(home)/\(label)") == 0 { return }
        }
        launchctl("bootout", "\(home)/\(label)")
        try? FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        (want as NSDictionary).write(to: plist, atomically: true)
        for _ in 0..<10 where launchctl("bootstrap", home, plist.path) != 0 { usleep(300_000) } // the old one can take a moment to end
    }
    @discardableResult private static func launchctl(_ a: String...) -> Int32 {
        let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/launchctl"); t.arguments = a
        t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice
        do { try t.run() } catch { return -1 }
        t.waitUntilExit(); return t.terminationStatus
    }
}
