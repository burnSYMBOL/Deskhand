import AppKit
import CPriv

/// Quits an app once its last window has been closed.
final class QuitOnClose {
    static let shared = QuitOnClose()
    private var watched: [pid_t: AXObserver] = [:]
    private var tokens: [Any] = []
    private var seen: [pid_t: Set<CGWindowID>] = [:]
    private let queue = DispatchQueue(label: "quit", qos: .utility)
    /// The last few apps that were quit, newest first. Shown on the page.
    private(set) var recent: [(name: String, at: Date)] = []

    /// Never quit these, whatever the lists say.
    static let untouchable: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter"]

    static func isUnity(_ id: String) -> Bool { id == "com.unity3d.unityhub" || id.hasPrefix("com.unity3d.UnityEditor") }

    static func shouldQuit(_ id: String, path: String, _ p: Prefs) -> Bool {
        guard p.quitOn, !untouchable.contains(id), id != (Bundle.main.bundleIdentifier ?? "") else { return false }
        func on(_ l: [AppRef]) -> Bool { l.contains { !$0.bundleID.isEmpty && $0.bundleID == id || $0.path == path } }
        return p.quitOnlyListed ? on(p.quitOnly) : !on(p.quitNever)
    }

    /// Unity Hub and every installed Unity editor, wherever the Hub put them.
    static func unityApps() -> [AppRef] {
        var urls = [URL(fileURLWithPath: "/Applications/Unity Hub.app")]
        let root = URL(fileURLWithPath: "/Applications/Unity/Hub/Editor")
        for v in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] { urls.append(v.appendingPathComponent("Unity.app")) }
        urls += NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "com.unity3d.UnityEditor5.x")
        var ids = Set<String>()
        return urls.filter { FileManager.default.fileExists(atPath: $0.path) }.map(AppRef.init(url:)).filter { ids.insert($0.id).inserted }
    }

    func update() {
        tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }; tokens = []
        watched.values.forEach { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource($0), .commonModes) }
        watched = [:]; queue.async { self.seen = [:] }
        guard Store.shared.now.quitOn, AX.trusted else { return }
        let c = NSWorkspace.shared.notificationCenter
        tokens.append(c.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            // An app can't be watched until it has finished starting, so try a few times.
            for t in [0.3, 1.5, 4] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { self?.watch(a) } }
        })
        tokens.append(c.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.watched[a.processIdentifier] = nil
            self?.queue.async { self?.seen[a.processIdentifier] = nil }
        })
        NSWorkspace.shared.runningApplications.forEach(watch)
    }

    private func watch(_ a: NSRunningApplication) {
        let pid = a.processIdentifier
        guard a.activationPolicy == .regular, watched[pid] == nil, pid != ProcessInfo.processInfo.processIdentifier else { return }
        var o: AXObserver?
        AXObserverCreate(pid, { _, el, name, _ in QuitOnClose.shared.event(AX(el), name as String) }, &o)
        guard let o else { return }
        let app = AXUIElementCreateApplication(pid)
        guard AXObserverAddNotification(o, app, kAXWindowCreatedNotification as CFString, nil) == .success else { return }
        AXObserverAddNotification(o, app, kAXFocusedWindowChangedNotification as CFString, nil)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        watched[pid] = o
        queue.async { self.note(pid) }
    }

    private func event(_ el: AX, _ name: String) {
        let pid = el.pid
        if name == kAXUIElementDestroyedNotification as String { closed(pid) } else { queue.async { self.note(pid) } }
    }

    /// Remembers the app's real windows and asks to hear when each one goes away. Splash screens have no close button and don't count.
    private func note(_ pid: pid_t) {
        for w in AX(pid: pid).windows where w.closeButton != nil {
            let id = w.windowID
            guard seen[pid]?.contains(id) != true else { continue }
            seen[pid, default: []].insert(id)
            DispatchQueue.main.async {
                guard let o = self.watched[pid] else { return }
                AXObserverAddNotification(o, w.el, kAXUIElementDestroyedNotification as CFString, nil)
            }
        }
    }

    /// Looks twice, because many apps close one window and open the next right after.
    func closed(_ pid: pid_t) {
        queue.asyncAfter(deadline: .now() + 0.5) {
            // Forget windows that are gone, so one that comes back under the same number is watched again.
            let ids = Set(AX(pid: pid).windows.map(\.windowID))
            self.seen[pid]?.formIntersection(ids)
            guard Self.windowCount(pid) == 0 else { return }
            self.queue.asyncAfter(deadline: .now() + 0.7) {
                guard Self.windowCount(pid) == 0, let a = NSRunningApplication(processIdentifier: pid), !a.isTerminated, !a.isHidden, a.activationPolicy == .regular,
                      Self.shouldQuit(a.bundleIdentifier ?? "", path: a.bundleURL?.path ?? "", Store.shared.now) else { return }
                a.terminate() // asks politely: the app can still offer to save
                DispatchQueue.main.async {
                    self.recent.insert((a.localizedName ?? "App", Date()), at: 0)
                    self.recent = Array(self.recent.prefix(5))
                    Live.shared.objectWillChange.send()
                }
            }
        }
    }

    /// Open windows, counting minimized ones and those on other desktops. -1 when the app doesn't answer.
    static func windowCount(_ pid: pid_t) -> Int {
        let app = AX(pid: pid, timeout: 1)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app.el, kAXWindowsAttribute as CFString, &v) == .success, let list = v as? [AXUIElement] else { return -1 }
        let here = list.map(AX.init).filter { $0.role == "AXWindow" && ($0.closeButton != nil || $0.bool("AXMinimized") == true || $0.isFullScreen) }.count
        if here > 0 { return here }
        return ScreenWindow.list([.optionAll]).filter {
            $0.pid == pid && $0.layer == 0 && $0.alpha > 0.05 && $0.frame.width > 150 && $0.frame.height > 100 && (dh_window_elsewhere($0.id) || $0.onScreen)
        }.count
    }
}
