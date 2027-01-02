import AppKit
import CoreAudio
import CPriv

/// Checks against real windows, with a throwaway app: Deskhand --live <what> <test app> <log file>
/// Moves the cursor for a few seconds. Never touches other apps' windows.
enum LiveChecks {
    static var pid: pid_t = 0, log = "", bad = 0
    static func wait(_ s: Double) {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
    }
    /// Lights the real screen up for about 20 seconds. Run a power meter beside it to see that more light really comes out.
    private static func brightCheck(follow: Bool) {
        guard Bright.possible else { print("no XDR screen"); exit(2) }
        let id = NSScreen.screens.first(where: Bright.able)!.id, b = Bright.shared, was = Bright.Panel.brightness(id) ?? 0, auto = Bright.Panel.auto(id) ?? false
        func table() -> Float { var r = [CGGammaValue](repeating: 0, count: 256), g = r, l = r, n: UInt32 = 0; CGGetDisplayTransferByTable(id, 256, &r, &g, &l, &n); return r[128] }
        let normal = table(), white = NSWindow(contentRect: NSScreen.main!.frame, styleMask: .borderless, backing: .buffered, defer: false); white.level = .statusBar; white.backgroundColor = .white; white.isReleasedWhenClosed = false; white.orderFrontRegardless()
        Bright.Panel.setAuto(id, follow); wait(0.5); let could = follow && Bright.Panel.auto(id) == true
        print("    before", was, "auto", auto, "table", normal); var p = Prefs(); p.brightOn = true; Store.shared.p = p; b.update(); print("bright"); wait(6)
        ok(b.on && abs((b.level[id] ?? 0) - 1.6) < 0.001 && abs(table() - normal * 1.6) < 0.004, "the colors are lifted: \(b.level[id] ?? 0)"); ok(Bright.Panel.brightness(id) ?? 0 > 0.98, "the brightness is all the way up"); if could { ok(Bright.Panel.auto(id) == false, "and doesn't follow the light in the room") }
        CGDisplayRestoreColorSyncSettings(); wait(0.3); NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp); wait(0.3); ok(abs(table() - normal * 1.6) < 0.004, "it comes back when macOS starts over with the colors")
        let use = { () -> Double in var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }; let u = use(); wait(6); print("    processor time in 6 s:", use() - u)
        p.brightLevel = 1.2; Store.shared.p = p; b.update(); wait(0.5); ok(abs(table() - normal * 1.2) < 0.004, "the slider changes it"); p.brightOn = false; Store.shared.p = p; b.update(); print("normal"); wait(3)
        ok(!b.on && abs(table() - normal) < 0.004 && (could ? Bright.Panel.brightness(id) ?? 1 < 0.98 : abs((Bright.Panel.brightness(id) ?? 0) - was) < 0.02), "everything is as before: \(table()), \(Bright.Panel.brightness(id) ?? 0)"); if could { ok(Bright.Panel.auto(id) == true, "also following the light in the room") }
        ok(Store.defaults.object(forKey: Bright.Panel.key) == nil, "nothing is left to put back"); Bright.Panel.setAuto(id, auto); Bright.Panel.set(id, was); white.orderOut(nil)
    }
    static func ok(_ c: Bool, _ w: String) { print(c ? "  ok    " : "  FAILED", w); if !c { bad += 1 } }
    static func said(_ s: String) -> Int { (try? String(contentsOfFile: log, encoding: .utf8))?.components(separatedBy: "\n").filter { $0.hasPrefix(s) }.count ?? 0 }
    static func lines(_ s: String) -> [String] { (try? String(contentsOfFile: log, encoding: .utf8))?.components(separatedBy: "\n").filter { $0.hasPrefix(s) } ?? [] }
    static func windows() -> [AX] { AX(pid: pid).windows.filter { $0.title.hasPrefix("Check window") } }
    static func near(_ a: CGRect?, _ b: CGRect?) -> Bool { guard let a, let b else { return false }; return abs(a.minX - b.minX) < 4 && abs(a.minY - b.minY) < 4 && abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4 }
    static func mouse(_ t: CGEventType, _ p: CGPoint, clicks: Int64 = 1) {
        let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
        e.setIntegerValueField(.mouseEventClickState, value: clicks); e.post(tap: .cghidEventTap); wait(0.03)
    }
    static func click(_ p: CGPoint, times: Int = 1) { mouse(.mouseMoved, p); wait(0.05); for i in 1...times { mouse(.leftMouseDown, p, clicks: Int64(i)); mouse(.leftMouseUp, p, clicks: Int64(i)) } }
    /// `direct` hands the events straight to Deskhand, for when Swish is running and keeps them to itself.
    static func swipe(_ p: CGPoint, dx: Int32, dy: Int32, direct: Bool = false) {
        for i in 0...7 {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: i == 7 ? 0 : dy, wheel2: i == 7 ? 0 : dx, wheel3: 0)!
            e.location = p
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i == 7 ? 4 : 2)
            if direct { _ = Swipes.shared.scroll(e) } else { e.post(tap: .cghidEventTap) }; wait(0.02)
        }
    }
    static func shot(_ n: String) { let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); t.arguments = ["-x", "-t", "jpg", (log as NSString).deletingLastPathComponent + "/" + n + ".jpg"]; try? t.run(); t.waitUntilExit() }

    static func run(_ what: String) -> Never {
        NSApp.setActivationPolicy(.accessory); NSApp.finishLaunching()
        let a = CommandLine.arguments
        if what == "links" { linksCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "keys" { keysCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "quietly" { quietCheck(a.count > 3 ? a[3] : ""); exit(bad == 0 ? 0 : 1) }
        if what == "left" { // only lists what would go, for every app or the ones named
            let all = Uninstall.apps(), t0 = Date(); var owner: [String: [String]] = [:]
            for x in all where a.count < 4 || a[3...].contains(x.name) { let l = Uninstall.leftovers(of: x, among: all); print("\(x.name) [\(x.bundleID)]"); for p in l { print(p.sure ? "   + " : "   ? ", p.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")); if p.sure { owner[p.url.path, default: []].append(x.name) } } }
            print("claimed by more than one app:"); for (k, v) in owner where v.count > 1 { print("   ", k, v) }; print(String(format: "%.1f s", Date().timeIntervalSince(t0))); exit(0)
        }
        if what == "comfort" { comfortCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "use" { useCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "still" { stillCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "job" { jobCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "bar" { barCheck(a.count > 3 ? a[3] : "."); exit(bad == 0 ? 0 : 1) }
        if what == "ask" { askCheck(a[3], a[4]); exit(bad == 0 ? 0 : 1) }
        if what == "maker" { makerCheck(a[3], a[4]); exit(bad == 0 ? 0 : 1) }
        if what == "news" { newsCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "homes" { homesCheck(a[3], a[4]); exit(bad == 0 ? 0 : 1) }
        if what == "full" { fullCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "side" { sideCheck(); exit(bad == 0 ? 0 : 1) }
        if what == "pass" { passCheck(a[3], a[4], a.count > 5 ? a[5] : "links"); exit(bad == 0 ? 0 : 1) }
        if what == "layout" { layoutCheck(a[3], a[4]); exit(bad == 0 ? 0 : 1) }
        if what == "update" { updateCheck(a[3], a[4]); exit(bad == 0 ? 0 : 1) }
        if what == "bright" { brightCheck(follow: false); brightCheck(follow: true); exit(bad == 0 ? 0 : 1) }
        if what == "menu" { menuCheck(a.count > 3 ? a[3] : "."); exit(bad == 0 ? 0 : 1) }
        if what == "own" { ownCheck(); exit(bad == 0 ? 0 : 1) }
        guard AX.trusted, a.count >= 5 else { print("needs Accessibility and a test app"); exit(2) }
        log = a[4]
        // These take over the cursor and the keyboard, so never start while somebody is using the Mac.
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
        if idle < 60, !["net", "netoff", "rest"].contains(what) { print("\(what): skipped, the Mac was used \(Int(idle)) seconds ago"); exit(3) }
        FileManager.default.createFile(atPath: log, contents: nil)
        let front = NSWorkspace.shared.frontmostApplication, cursor = NSScreen.flip(NSEvent.mouseLocation)
        let ref = AppRef(name: "Check", path: a.contains("copy") ? "/Applications/Somewhere else.app" : a[3], bundleID: "com.deskhand.check")
        var p = Prefs(); p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.pickerOn = false; p.netOn = false; p.menuIcon = false; p.quitOnlyListed = true; p.quitOnly = [ref]; p.blocked = [ref]
        switch what { case "windows": p.snapOn = true; case "seam": p.snapOn = true; p.dragOn = false; case "smooth": p.mouseOn = true; p.smoothOn = true; case "wheel": p.mouseOn = true; case "text", "spell": p.barOn = true; case "words": p.barOn = a.contains("bar"); case "mission": p.mcOn = true; case "quit": p.quitOn = true; case "net": p.netOn = true; case "rest": p.snapOn = true; p.mouseOn = true; p.barOn = true; p.mcOn = true; p.quitOn = true; default: break }
        Store.shared.p = p
        Engine.apply()
        wait(0.4)
        let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true; c.arguments = [log] + (what == "net" || what == "netoff" ? a.contains("quiet") ? ["quiet", "web"] : ["web"] + (a.contains("hammer") ? ["hammer"] : []) : [])
        c.activates = !["net", "netoff", "rest"].contains(what)
        var t: NSRunningApplication?
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: a[3]), configuration: c) { x, _ in DispatchQueue.main.async { t = x } }
        for _ in 0..<50 where t == nil { wait(0.1) }
        guard let t else { print("test app did not open"); exit(2) }
        pid = t.processIdentifier
        for _ in 0..<50 where said("ready") == 0 { wait(0.1) }
        wait(0.8)
        print(what)
        switch what {
        case "windows": windowsCheck()
        case "wheel", "wheeloff": wheelCheck()
        case "seam": seamCheck()
        case "smooth": smoothCheck()
        case "text": textCheck()
        case "spell": spellCheck()
        case "mission": missionCheck()
        case "words": wordsCheck()
        case "rest": restCheck(ref)
        case "quit": quitCheck()
        default:
            if a.contains("quiet") {
                let l = Firewall.shared.looks; wait(40); let g = said("got"), n = g + said("stopped")
                ok(what == "net" ? g == 0 && n > 5 : g > n / 2 && n > 5, "one try now and then: \(g) of \(n) got through \(lines("got"))"); if what == "net" { print("    looks a second:", (Firewall.shared.looks - l) / 40, " tries stopped:", Firewall.shared.stops) }
                ok(said("web loaded") == (what == "net" ? 0 : 1), "web page"); break
            }
            wait(a.contains("hammer") ? 10 : 4); print("   ", Dictionary(grouping: lines("web"), by: { $0 }).mapValues(\.count))
            if a.contains("hammer") { let g = said("got"); print("    downloads tried:", said("got") + said("stopped") + said("nothing"), "stopped:", said("stopped")); ok(what == "net" ? g == 0 : g > 20, "\(g) downloads got through") }; ok(said("web loaded") == (what == "net" ? 0 : 1), what == "net" ? "a web page in a blocked app does not load" : "the same page loads when not blocked"); if what == "net" { print("    tries stopped:", Firewall.shared.stops) }
        }
        kill(t.processIdentifier, SIGKILL)
        CGWarpMouseCursorPosition(cursor); front?.activate()
        wait(0.2)
        exit(bad == 0 ? 0 : 1)
    }

    static func windowsCheck() {
        guard let w = windows().first(where: { $0.title == "Check window 2" }), let start = w.frame, let s = NSScreen.main else { ok(false, "test window found"); return }
        let u = s.usable, gap = Store.shared.now.gap
        for spot in [Spot.left, .right, .full, .topRight, .leftThird] {
            Snapper.shared.queue.sync { _ = Snapper.shared.place(w, spot) }
            ok(near(w.frame, spot.frame(in: u, gap: gap)), "\(spot.label): \(w.frame ?? .zero)")
        }
        ok(NSScreen.main!.usable.contains(w.frame!), "stays clear of the Dock and menu bar")
        Snapper.shared.queue.sync { _ = Snapper.shared.place(w, .restore) }
        ok(near(w.frame, start), "goes back where it was")
        func bar() -> CGPoint { let f = w.frame!; return CGPoint(x: f.midX + 60, y: f.minY + 12) }
        let down: Int32 = Wheel.natural ? -14 : 14
        for (name, dx, dy, spot) in [("swipe up", Int32(0), down, Spot.full), ("swipe left", -14, 0, .left), ("swipe right", 14, 0, .right)] {
            let q = bar(); mouse(.mouseMoved, q); wait(0.1)
            let ev = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)!)!
            // Made-up events aren't marked as natural, so aim them the other way.
            let f: Int32 = ev.isDirectionInvertedFromDevice ? 1 : -1
            swipe(q, dx: dx * f, dy: (Wheel.natural ? dy : -dy) * f, direct: true); wait(0.6)
            // Another window app on this Mac may answer the same swipe afterwards, so look at what Deskhand itself did.
            ok(Snapper.shared.last?.spot == spot && near(Snapper.shared.last?.frame, spot.frame(in: u, gap: gap)), "\(name) on the title bar: \(Snapper.shared.last?.frame ?? .zero), now \(w.frame ?? .zero)")
        }
        print("    title bar swipes that reached Deskhand:", Swipes.shared.begun)
        ok(said("scroll") == 0, "the app never saw the swipe")
        Snapper.shared.queue.sync { _ = Snapper.shared.place(w, .restore) }
        let c = CGPoint(x: w.frame!.midX, y: w.frame!.midY); mouse(.mouseMoved, c); let was = w.frame; swipe(c, dx: 0, dy: 10); wait(0.4)
        ok(near(w.frame, was), "scrolling inside the window moves nothing"); ok(said("scroll") > 0, "and the app gets that scroll")
        if !AppleTiling.on || CommandLine.arguments.contains("edge") {
            let q = bar(); mouse(.mouseMoved, q); mouse(.leftMouseDown, q)
            for i in 1...20 { mouse(.leftMouseDragged, CGPoint(x: q.x - q.x * CGFloat(i) / 20, y: q.y + 60)) }
            wait(0.2); shot("edge"); mouse(.leftMouseUp, CGPoint(x: 0, y: q.y + 60)); wait(0.8)
            ok(Snapper.shared.last?.spot == .left, "dragging to the left edge snaps left: \(w.frame ?? .zero)")
        }
        Snapper.shared.act(.left, on: w, offerOther: false); wait(0.3)
        Store.shared.p.pickerOn = true
        Snapper.shared.act(.left, on: w); wait(1.6); shot("picker"); OtherHalf.shared.hide()
    }

    /// The list of connections against what `lsof` says. Touches nothing, so it may run at any time.
    /// Deskhand's own window has to snap like any other. Stays behind everything and leaves the cursor alone.
    /// Presses F19 with every modifier, which nothing uses, and only listens. No window moves and the cursor stays free.
    static func held() -> Bool { !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]) }
    static func keysCheck() {
        guard AX.trusted else { print("needs Accessibility"); exit(2) }
        _ = NSApplication.shared; let k = HotKeys.shared, all = 0x1B00, c = Combo(code: 0x50, mods: all); var got: [String] = []; k.heard = { got.append($0) }
        // Shortcuts arrive as events, so the app's event loop has to run, not just the clock.
        NSApp.finishLaunching()
        func wait(_ t: Double) { let end = Date(timeIntervalSinceNow: t); while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: min(end, Date(timeIntervalSinceNow: 0.05)), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } } }
        func press() { got = []; for down in [true, false] { let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: 0x50, keyDown: down); e?.flags = down ? [.maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn] : []; e?.post(tap: .cghidEventTap); wait(0.05) }; wait(0.4) }
        var p = Prefs(); p.hotkeysOn = true; p.keys = Dictionary(uniqueKeysWithValues: Spot.allCases.map { ($0.rawValue, Combo.cleared) }); p.keys["left"] = c
        Store.shared.p = p; k.update(); wait(0.3); press(); ok(got == ["left"], "the new keys do their action: \(got)")
        p.keys["left"] = .cleared; p.keys["center"] = c; Store.shared.p = p; k.update(); press(); ok(got == ["center"], "moving the keys to another action works at once: \(got)")
        k.paused = true; press(); ok(got.isEmpty, "quiet while new keys are being chosen"); k.paused = false; press(); ok(got == ["center"], "and back afterwards")
        guard let f = NSWorkspace.shared.frontmostApplication, let u = f.bundleURL else { ok(false, "an app is in front"); return }
        p.snapSkips = [AppRef(name: "front", path: u.path, bundleID: f.bundleIdentifier ?? "")]; Store.shared.p = p; k.update(); press(); ok(got.isEmpty && k.away, "an app on the list keeps its keys")
        p.snapSkips = []; Store.shared.p = p; k.update(); press(); ok(got == ["center"], "taking it off the list brings them back")
        p.keys["center"] = .cleared; Store.shared.p = p; k.update(); press(); ok(got.isEmpty, "cleared keys do nothing")
        let l = Layout(name: "L", places: []); p.layouts = [l]; p.keys[l.key] = c; Store.shared.p = p; k.update(); press(); ok(got == [l.key], "a layout has keys of its own: \(got)"); ok(!held(), "no key is left held")
    }
    /// Saves where the test app's windows are, moves, minimizes and closes them, and puts them back. Other apps' windows and the cursor are left alone.
    static func layoutCheck(_ app: String, _ to: String) {
        guard AX.trusted else { print("needs Accessibility"); exit(2) }
        log = to; FileManager.default.createFile(atPath: log, contents: nil); var p = Prefs(); p.menuIcon = false; Store.shared.p = p
        let c = NSWorkspace.OpenConfiguration(); c.arguments = [log]; c.activates = false; var t: NSRunningApplication?
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c) { x, _ in DispatchQueue.main.async { t = x } }
        for _ in 0..<80 where said("ready") == 0 || t == nil { wait(0.1) }
        guard let first = t else { ok(false, "the test app opens"); return }; pid = first.processIdentifier; wait(1)
        func put(_ l: [Layout.Place]) { var over = false; Layouts.shared.put(l) { over = true }; for _ in 0..<250 where !over { wait(0.1) }; wait(0.3) }
        func same(_ a: [Layout.Place], _ b: [Layout.Place]) -> Bool { a.count == b.count && a.allSatisfy { x in b.contains { y in y.title == x.title && y.screen == x.screen && [x.part.minX - y.part.minX, x.part.minY - y.part.minY, x.part.width - y.part.width, x.part.height - y.part.height].allSatisfy { abs($0) < 0.004 } } } }
        let s = NSScreen.main!.usable, all = windows(); print("layout"); ok(all.count >= 2, "\(all.count) test windows")
        for (i, w) in all.enumerated() { Snapper.shared.queue.sync { Snapper.shared.fit(w, CGRect(x: s.minX + 60 + CGFloat(i) * 420, y: s.minY + 50, width: 400, height: 380)) } }; wait(0.4)
        let l = Layouts.shared.look(only: pid); ok(l.count == all.count && Set(l.map(\.title)).count == l.count && !l[0].screen.isEmpty, "all of them are saved, with their titles")
        for w in all { Snapper.shared.queue.sync { Snapper.shared.fit(w, CGRect(x: s.maxX - 520, y: s.maxY - 420, width: 500, height: 400)) } }; wait(0.4); ok(!same(l, Layouts.shared.look(only: pid)), "moved away"); put(l)
        var now = Layouts.shared.look(only: pid); ok(same(l, now), "and all back in their places"); ok(now.first?.title == l.first?.title, "the one on top is on top again")
        all[0].set("AXMinimized", kCFBooleanTrue); wait(1); first.hide(); wait(0.5); put(l); now = Layouts.shared.look(only: pid); ok(same(l, now), "also from the Dock, and when the app was hidden")
        kill(pid, SIGTERM); for _ in 0..<50 where !first.isTerminated { wait(0.1) }; ok(first.isTerminated, "the app is closed")
        p.layoutsOpen = false; Store.shared.p = p; put(l); ok(NSRunningApplication.runningApplications(withBundleIdentifier: "com.deskhand.check").isEmpty, "stays closed when the user doesn't want apps opened")
        p.layoutsOpen = true; Store.shared.p = p; let t0 = Date(); put(l); let again = NSRunningApplication.runningApplications(withBundleIdentifier: "com.deskhand.check").first
        if let again { now = Layouts.shared.look(only: again.processIdentifier); ok(same(l, now), "a closed app is opened and its windows placed, after \(String(format: "%.1f", Date().timeIntervalSince(t0))) s"); kill(again.processIdentifier, SIGTERM) } else { ok(false, "opens the app") }
        p.awakeApps = [AppRef(url: URL(fileURLWithPath: app))]; Store.shared.p = p; wait(1); let watcher = NSWorkspace.shared.observe(\.runningApplications) { _, _ in DispatchQueue.main.async { Awake.shared.apps() } }; Awake.shared.apps(); ok(!Awake.shared.now.any, "may sleep while the app is closed")
        t = nil; NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c) { x, _ in DispatchQueue.main.async { t = x } }; for _ in 0..<60 where !Awake.shared.now.any { wait(0.1) }; ok(Awake.shared.now.why == "While Check is open", "stays awake as soon as it opens: \(Awake.shared.now.why)")
        wait(1); if let t { kill(t.processIdentifier, SIGTERM) }; for _ in 0..<60 where Awake.shared.now.any { wait(0.1) }; ok(!Awake.shared.now.any, "and may sleep once it was quit"); watcher.invalidate()
    }
    /// Swaps a copy of the app for the one in a download, as an update does. First looks at what GitHub has.
    static func updateCheck(_ dmg: String, _ copy: String) {
        print("update"); let up = Updater.shared, d = URL(fileURLWithPath: dmg), app = URL(fileURLWithPath: copy), v = app.appendingPathComponent("Contents/Info.plist")
        func version() -> String { NSDictionary(contentsOf: v)?["CFBundleShortVersionString"] as? String ?? "" }
        up.look(); for _ in 0..<250 where up.busy { wait(0.1) }; switch up.step { case .newest, .found: ok(true, "GitHub answers: \(up.step)"); default: ok(false, "GitHub answers: \(up.step)") }
        guard let sha = Updater.print(of: d), let size = try? d.resourceValues(forKeys: [.fileSizeKey]).fileSize else { ok(false, "the download is there"); return }
        var r = Release(version: String(d.lastPathComponent.split(separator: "-")[1]), page: d, file: d, size: size, sha: sha), rule: SecRequirement?, me: SecStaticCode?; let was = version()
        SecStaticCodeCreateWithPath(app as CFURL, [], &me); SecCodeCopyDesignatedRequirement(me!, [], &rule)
        func tries(_ r: Release, _ q: SecRequirement?) -> String { do { try Updater.install(d, r, over: app, rule: q); return "" } catch { return (error as? Updater.Trouble)?.text ?? "\(error)" } }
        r.sha = String(repeating: "0", count: 64); ok(tries(r, rule).contains("damaged") && version() == was, "a damaged download is refused"); r.sha = sha
        var other: SecRequirement?; SecRequirementCreateWithString("identifier \"com.deskhand.Deskhand\" and anchor apple" as CFString, [], &other); ok(tries(r, other).contains("signed") && version() == was, "one signed by somebody else is refused")
        let real = r.version; r.version = "99.0"; ok(tries(r, rule).contains("another version") && version() == was, "one with another version inside is refused"); r.version = real
        ok(tries(r, nil).contains("can't update") && version() == was, "a copy without a signature of its own doesn't try")
        let e = tries(r, rule); ok(e.isEmpty && version() == real && Updater.genuine(app, rule!), "\(was) became \(version()) \(e)")
        if let u = URL(string: "https://github.com/burnSYMBOL/Deskhand/releases/download/v1.8.2/Deskhand-1.8.2-mac-apple-silicon.dmg") { up.get(Release(version: "1.8.2", page: u, file: u, size: 1, sha: sha)); wait(1); ok({ if case .failed = up.step { return true }; return false }(), "the check program itself never updates") }
    }
    /// A blocked test app gets a pass; it makes a new connection every half second.
    /// An app nobody has answered for, trying hard to get online; then a loose program started by macOS itself, as something nasty would be. With the log on.
    static func askCheck(_ app: String, _ to: String) {
        log = to; FileManager.default.createFile(atPath: log, contents: nil); Journal.file = URL(fileURLWithPath: to + ".journal"); try? FileManager.default.removeItem(at: Journal.file)
        var p = Prefs(); p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.menuIcon = false; p.netStays = false; p.askOn = true; p.logOn = true
        p.askKnown = Newcomer.present().filter { !$0.contains("Check.app") }; Store.shared.p = p; Firewall.shared.update(); Journal.shared.set(true)
        let bag = Store.shared.changed.sink { _ in Firewall.shared.update(); Ask.shared.update() }; wait(2.5) // not the whole engine, which also looks after the background copy
        func launch() -> NSRunningApplication? {
            let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true; c.arguments = [log, "web", "hammer"]; c.activates = false; var t: NSRunningApplication?
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c) { x, _ in DispatchQueue.main.async { t = x } }; for _ in 0..<50 where t == nil { wait(0.1) }; return t
        }
        guard let one = launch() else { ok(false, "the test app opens"); return }
        var asked = 0.0; let t0 = Date(); for _ in 0..<60 where asked == 0 { wait(0.05); if Ask.shared.wants.contains(where: { $0.path == app }) { asked = Date().timeIntervalSince(t0) } }
        ok(asked > 0, String(format: "asks about the new app, %.2f s after it opened", asked)); wait(9)
        ok(said("got") == 0 && said("web loaded") == 0 && said("stopped") > 3, "before the answer nothing gets through: \(said("got")) of \(said("got") + said("stopped")) downloads, \(said("web loaded")) pages")
        ok(Ask.shared.wants.filter { $0.path == app }.count == 1 && Ask.shared.wants.first?.maker == .nobody, "asked once, and says that nobody known signed it"); print("    asking about:", Ask.shared.wants.map(\.path))
        Ask.shared.answer(app, .allow); wait(5); let got = said("got"); ok(got > 3, "after Allow it is online, without opening it again (\(got) downloads)"); kill(one.processIdentifier, SIGKILL); wait(0.5)
        // The loose program
        let loose = to + ".loose", label = "com.deskhandcheck.loose\(getpid())"; try? FileManager.default.removeItem(atPath: loose); try? FileManager.default.copyItem(atPath: (app as NSString).deletingLastPathComponent + "/Loose", toPath: loose) // Tests/loose.c, built next to the test app
        func ctl(_ x: String...) { let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/launchctl"); t.arguments = x; try? t.run(); t.waitUntilExit() }
        let page = to + ".page"; try? FileManager.default.removeItem(atPath: page); ctl("submit", "-l", label, "--", loose, page); wait(5)
        ok(Ask.shared.wants.contains { $0.path == loose }, "asks about a loose program in the background"); let b = (try? Data(contentsOf: URL(fileURLWithPath: page)))?.count ?? 0; ok(b == 0, "which got nothing: \(b) bytes"); ctl("remove", label)
        Ask.shared.answer(loose, .block); wait(0.3); ok(Store.shared.p.blocked.contains { $0.path == loose } && Ask.shared.wants.allSatisfy { $0.path != loose }, "Keep offline puts it on the list of blocked programs")
        wait(3.5); Journal.shared.finish(); let v = Journal.load(), mine = v.filter { $0.path == app }
        ok(mine.contains { $0.stopped } && mine.contains { !$0.stopped && !$0.host.isEmpty && $0.port == 443 }, "the log has both its stopped tries and where it went after"); ok(v.contains { $0.path == loose && $0.stopped }, "and the loose program")
        print("    in the log:", v.count, "lines,", Set(v.map(\.name)).sorted().joined(separator: ", "), "| without an address:", v.filter { $0.host.isEmpty }.count, "| looks:", Journal.shared.looks)
        for f in [loose, page, Journal.file.path] { try? FileManager.default.removeItem(atPath: f) }; Firewall.shared.stop(); _ = bag
    }
    static func open(_ app: String, _ args: [String]) -> NSRunningApplication? {
        let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true; c.arguments = args; c.activates = false; var t: NSRunningApplication?
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c) { x, _ in DispatchQueue.main.async { t = x } }; for _ in 0..<50 where t == nil { wait(0.1) }; return t
    }
    /// The test app is let online, but is made to look as if somebody else had signed it before.
    static func makerCheck(_ app: String, _ to: String) {
        log = to; FileManager.default.createFile(atPath: log, contents: nil)
        var p = Prefs(); p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.menuIcon = false; p.netStays = false; p.askOn = true; p.askKnown = Newcomer.present() + [app]; Store.shared.p = p
        Makers.keep(app, .init(key: "TEAM123", name: "Made by Example Games", stamp: "before")); Firewall.shared.update(); let bag = Store.shared.changed.sink { _ in Firewall.shared.update(); Ask.shared.update() }; wait(2.5)
        guard let one = open(app, [log, "web", "hammer"]) else { ok(false, "the test app opens"); return }
        var asked = 0.0; let t0 = Date(); for _ in 0..<120 where asked == 0 { wait(0.05); if Ask.shared.wants.contains(where: { $0.path == app && $0.was == "Made by Example Games" }) { asked = Date().timeIntervalSince(t0) } }
        ok(asked > 0, String(format: "asks again about an app whose maker changed, %.1f s after it opened", asked)); wait(4)
        ok(said("got") == 0 && said("stopped") > 2, "nothing got through: \(said("got")) of \(said("got") + said("stopped"))"); ok(Ask.shared.wants.first { $0.path == app }?.maker == .nobody && !Store.shared.p.askKnown.contains(app), "and says that nobody known made it now")
        Ask.shared.answer(app, .allow); wait(4); ok(said("got") > 3 && Makers.has(app)?.key == "", "after Allow it is online, and remembered as it is now"); let was = said("got"); wait(2); ok(said("got") > was && Ask.shared.wants.allSatisfy { $0.path != app }, "without asking again")
        kill(one.processIdentifier, SIGKILL); Firewall.shared.stop(); _ = bag
    }
    /// Charges for a few seconds with macOS's own limit, and puts it back. Only when that limit is on and holds the battery right now.
    static func fullCheck() {
        let limit = dh_limit_get(); guard let i = Charge.Info.read(), limit < 100, i.plugged, !i.charging, i.percent < 98 else { print("needs a battery that is held at macOS's limit"); exit(3) }
        var p = Prefs(); p.limitOn = true; p.limit = Int(limit); Store.shared.p = p; Charge.update(); wait(1)
        func until(_ s: Double, _ f: () -> Bool) -> Double { let t = Date(); while Date().timeIntervalSince(t) < s, !f() { wait(0.25) }; return Date().timeIntervalSince(t) }
        Charge.once(true); let a = until(100) { Charge.Info.read()?.charging == true }; ok(Charge.Info.read()?.charging == true && Charge.full.begun, String(format: "charges past %d%% after %.1f s", limit, a)); print("    macOS says the limit is", dh_limit_get(), "| listening:", PowerNews.shared.listening)
        Charge.once(false); let b = until(25) { dh_limit_get() == limit && Charge.Info.read()?.charging == false }; ok(dh_limit_get() == limit, "the limit of \(limit)% is back"); ok(Charge.Info.read()?.charging == false, String(format: "and holds again after %.1f s", b)); ok(PowerNews.shared.listening.isEmpty, "nothing listens any more")
        if dh_limit_get() != limit { _ = dh_limit_set(limit) }
    }
    /// A real startup item that only runs `sleep`.
    static func newsCheck() {
        let tag = "com.deskhandcheck.news\(getpid())", f = NSHomeDirectory() + "/Library/LaunchAgents/\(tag).plist"; func write(_ c: [String]) { (["Label": tag, "ProgramArguments": c, "RunAtLoad": true] as NSDictionary).write(toFile: f, atomically: true) }
        var p = Prefs(); p.startNews = true; Store.shared.p = p; StartNews.shared.update(); wait(3); ok(Ask.shared.news.isEmpty, "what is there already is no news")
        write(["/bin/sleep", "60"]); Launch.ctl("bootstrap", "gui/\(getuid())", f); var t = 0.0; while t < 8, Ask.shared.news.isEmpty { wait(0.1); t += 0.1 }
        ok(Ask.shared.news.map(\.job.label) == [tag] && Ask.shared.news.first?.maker == .apple, String(format: "tells about a new one within %.1f s", t))
        if let n = Ask.shared.news.first { Ask.shared.start(n.id, keep: false); for _ in 0..<50 where !Ask.shared.news.isEmpty { wait(0.1) }; let j = Launch.jobs(service: false).first { $0.label == tag }; ok(Ask.shared.news.isEmpty && j?.on == false && j?.pid == nil, "Turn off turns it off") }
        write(["/bin/sleep", "61"]); wait(4); ok(Ask.shared.news.isEmpty, "the same program again is no news"); write(["/bin/cat"]); wait(4); ok(Ask.shared.news.count == 1, "another program behind the same name is")
        try? FileManager.default.removeItem(atPath: f); wait(4); ok(Ask.shared.news.isEmpty, "and the note goes when the entry does")
        Launch.ctl("enable", "gui/\(getuid())/\(tag)"); Launch.ctl("bootout", "gui/\(getuid())/\(tag)"); p.startNews = false; Store.shared.p = p; StartNews.shared.update()
    }
    /// Opens the test app in the background. Needs Accessibility, but neither cursor nor keyboard.
    static func homesCheck(_ app: String, _ to: String) {
        guard AX.trusted else { print("needs Accessibility"); exit(2) }; log = to; FileManager.default.createFile(atPath: log, contents: nil)
        let ref = AppRef(url: URL(fileURLWithPath: app)); var p = Prefs(); p.homes = [Home(app: ref, spot: .right)]; p.quitOn = false; Store.shared.p = p; Homes.shared.apps(); Live.shared.listen(); wait(0.5)
        func go(_ s: Spot) -> NSRunningApplication? { guard let a = open(app, [log, "web"]) else { return nil }; pid = a.processIdentifier; wait(3); let f = windows().compactMap(\.frame), g = s.frame(in: NSScreen.screens[0].usable, gap: p.gap); ok(f.filter { near($0, g) }.count == 1 && f.count == 2, "opens in its place, and its second window is left alone (\(s.label))"); return a }
        guard let one = go(.right) else { ok(false, "the test app opens"); return }
        if let w = windows().first(where: { near($0.frame, Spot.right.frame(in: NSScreen.screens[0].usable, gap: p.gap)) }) { w.move(to: CGPoint(x: 200, y: 200)); wait(1.5); ok(abs((w.frame?.minX ?? 0) - 200) < 3, "after that it may be moved") }
        kill(one.processIdentifier, SIGKILL); wait(1); p.homes[0].spot = .topLeft; Store.shared.p = p; Homes.shared.apps(); if let two = go(.topLeft) { p.homes = []; Store.shared.p = p; Homes.shared.apps(); kill(two.processIdentifier, SIGKILL) }
    }
    static func passCheck(_ app: String, _ to: String, _ kind: String) {
        log = to; FileManager.default.createFile(atPath: log, contents: nil)
        let ref = AppRef(url: URL(fileURLWithPath: app)); var p = Prefs()
        p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.menuIcon = false; p.netStays = false; p.blocked = [ref]
        let pass = kind == "links" || kind == "exact" ? Pass.make(ref.id, .links, 6) : kind == "minutes" ? Pass(app: ref.id, until: Date().addingTimeInterval(11)) : Pass.make(ref.id, .opens, 1)
        p.passes = [pass]; Store.shared.p = p; Passes.shared.update(); Firewall.shared.update(); Live.shared.listen(); let bag = Store.shared.changed.sink { Engine.apply($0, Store.shared.p) }; wait(2)
        func launch() -> NSRunningApplication? {
            let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true; c.arguments = [log, "count"] + (kind == "exact" ? ["helpers"] : []); c.activates = false; var t: NSRunningApplication?
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c) { x, _ in DispatchQueue.main.async { t = x } }; for _ in 0..<50 where t == nil { wait(0.1) }; return t
        }
        guard let one = launch() else { ok(false, "the test app opens"); return }
        if kind == "opens" {
            wait(8); let got = said("got"); ok(got > 3, "online during its open (\(got) loads)"); ok(Passes.shared.used[pass.id] == 1, "counted as one open")
            kill(one.processIdentifier, SIGTERM); wait(1.5); ok(Store.shared.p.passes.isEmpty, "over when it quits"); let was = said("got"); let two = launch(); wait(9)
            ok(said("got") == was && said("stopped") > 0, "blocked the next time (\(said("got") - was) of \(said("got") - was + said("stopped")) through)"); if let two { kill(two.processIdentifier, SIGTERM) }
        } else {
            for _ in 0..<50 where !Store.shared.p.passes.isEmpty { wait(0.5) }
            let got = said("got"), used = Passes.shared.used[pass.id]; ok(Store.shared.p.passes.isEmpty, "the pass ended"); wait(6)
            ok(kind == "exact" ? got == 6 : kind == "links" ? (3...6).contains(got) : got > 3, "\(got) loads came through\(kind == "links" ? " of 6 allowed connections, a page may take two" : kind == "exact" ? " of exactly 6 allowed connections" : ""), last count \(used.map(String.init) ?? "-")")
            ok(said("got") <= got && said("stopped") >= 2, "after that nothing did (\(said("stopped")) stopped)"); kill(one.processIdentifier, SIGTERM)
        }
        Firewall.shared.stop(); _ = bag
    }
    /// The settings window as a program of its own, used the way a person would.
    /// A real startup item, made for this. macOS shows a note about it, so this is not part of the fast checks.
    static func jobCheck() {
        let tag = "com.deskhandcheck.job\(getpid())"
        let au2 = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(tag).plist"); (["Label": tag, "ProgramArguments": ["/bin/sleep", "60"], "RunAtLoad": true] as NSDictionary).write(to: au2, atomically: true)
        Launch.ctl("bootstrap", "gui/\(getuid())", au2.path); func j() -> Launch.Job? { Launch.jobs(service: false).first { $0.label == tag } }
        if let a = j() {
            ok(a.on && a.pid != nil && a.atStart, "a startup item is on and running: \(a)"); ok(Launch.set(a, on: false) == nil, "turned off"); usleep(400_000); ok(j()?.on == false && j()?.pid == nil && FileManager.default.fileExists(atPath: au2.path), "off, and its file is still there"); ok(Launch.set(a, on: true) == nil, "turned on"); usleep(400_000); ok(j()?.on == true && j()?.pid != nil, "and running again")
        } else { ok(false, "finds a startup item") }
        Launch.ctl("bootout", "gui/\(getuid())/\(tag)"); try? FileManager.default.removeItem(at: au2)
    }
    /// The black menu bar, calendar and cup, for a few seconds in the real menu bar. Needs neither cursor nor permission.
    /// A program that keeps a processor core busy for three seconds has to show up with its energy, and the file has to hold it.
    static func useCheck() {
        BatteryUse.file = FileManager.default.temporaryDirectory.appendingPathComponent("deskhand-use.log"); try? FileManager.default.removeItem(at: BatteryUse.file)
        let a = BatteryUse.counts(), c0 = BatteryUse.chip(), light = BatteryUse.Light(); light.start(); var all = 0.0, n = 0.0, t = Process()
        func busy() { t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/yes"); t.standardOutput = FileHandle.nullDevice; try? t.run() }
        busy(); for i in 0..<12 { wait(1); all += max(0, dh_watts("PSTR")); n += 1; if i == 5 { t.terminate() } } // it has ended long before the second reading
        let t0 = Date(), b = BatteryUse.counts(), c1 = BatteryUse.chip(), ms = Date().timeIntervalSince(t0) * 1000; light.mark(); let r = BatteryUse.rest(c0, c1, screen: light.joules, asleep: 0), use = BatteryUse.between(a, b, seconds: n)
        let mine = b.first { $0.value.pids.contains(getpid()) }, j = mine.map { use[$0.key] ?? 0 } ?? 0, apps = use.values.reduce(0, +)
        ok(j > 6, String(format: "a busy program that has ended still counts for its app: %.1f joules", j)); ok(ms < 60, String(format: "%d apps and programs read in %.1f ms", b.count, ms))
        ok(c1.known && apps > (r.processor + r.graphics) * 0.6 && apps < (r.processor + r.graphics) * 1.1, String(format: "together they come close to the chip's own meter: %.1f and %.1f joules", apps, r.processor + r.graphics))
        let parts = apps + max(0, r.processor + r.graphics - apps) + r.memory + r.screen; ok(parts < all * 1.15 && all > 0, String(format: "all that is measured, %.1f W, fits in what the Mac uses, %.1f W", parts / n, all / n))
        let l = BatteryUse.Load.read(), l0 = BatteryUse.Load(now: l.now, up: l.up - 10); ok(l.times > 0 && l.sum / l.times / 1000 > 1 && l.sum / l.times / 1000 < 200 && BatteryUse.Load.joules(l0, l) != nil, String(format: "macOS adds up what the whole Mac uses: %.1f W on average since it started, %.1f W now", l.sum / l.times / 1000, l.now))
        let i = Charge.Info.read(); ok((i?.full ?? 0) > 50_000 && i!.full < 500_000, String(format: "a full battery holds %.0f Wh, now %.0f", (i?.full ?? 0) / 3600, (BatteryUse.holds() ?? 0) / 3600))
        for x in BatteryUse.shares(BatteryUse.drains(a, b, rest: r, real: all, percent: all / n, full: 100 * n, seconds: n, at: Date(), fresh: true, owner: BatteryUse.owner), span: 0).apps { print(String(format: "    %6.2f W  ", x.percent) + x.name + (x.note.isEmpty ? "" : " (\(x.note))")) }
    }
    /// Opens Deskhand's menu for a few seconds and turns a page of the calendar in it with real clicks, so it waits for nobody to be at the Mac.
    static func menuCheck(_ dir: String) {
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!); if idle < 60 { print("menu: skipped, the Mac was used \(Int(idle)) seconds ago"); exit(3) }
        let cursor = NSScreen.flip(NSEvent.mouseLocation); defer { CGWarpMouseCursorPosition(cursor) }
        var p = Prefs(); p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.netOn = false; p.batteryIcon = false; Store.shared.p = p; MenuButton.shared.update(); wait(1)
        guard let b = MenuButton.shared.button else { ok(false, "the icon is there"); return }
        func later(_ s: Double, _ f: @escaping () -> Void) { RunLoop.main.add(Timer(timeInterval: s, repeats: false) { _ in f() }, forMode: .common) }
        func view() -> NSView? { NSApp.windows.lazy.compactMap { w in w.isVisible ? w.contentView.flatMap(find) : nil }.first }
        func find(_ v: NSView) -> NSView? { String(describing: type(of: v)).contains("NSHostingView") ? v : v.subviews.lazy.compactMap(find).first }
        func shot(_ n: String) { guard let w = view()?.window else { return }; let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); t.arguments = ["-x", "-o", "-l\(w.windowNumber)", dir + "/\(n).png"]; try? t.run(); t.waitUntilExit() }
        later(0.8) { ok(view() != nil, "the month is in the open menu"); shot("menu-1")
            press(106, 26) }
        later(1.8) { ok(view() != nil, "a click on an arrow keeps the menu open"); shot("menu-2"); press(106, 26) }; later(2.6) { ok(view() != nil, "and so does another"); shot("menu-3") }; later(3.4) { AppDelegate.shared.closeMenu() }
        func press(_ x: CGFloat, _ y: CGFloat) {
            guard let v = view(), let w = v.window else { return }; let at = NSScreen.flip(w.convertPoint(toScreen: v.convert(NSPoint(x: v.bounds.width / 2 + x, y: v.isFlipped ? y : v.bounds.height - y), to: nil)))
            for (n, k) in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp].enumerated() { DispatchQueue.global().asyncAfter(deadline: .now() + Double(n) * 0.08) { CGEvent(mouseEventSource: nil, mouseType: k, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap) } }
        }
        b.performClick(nil); wait(0.5); ok(view() == nil, "the month goes with the menu")
    }
    static func barCheck(_ dir: String) {
        func strip() -> CGRect? {
            (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).first { $0["kCGWindowOwnerPID"] as? Int32 == getpid() && ($0["kCGWindowLayer"] as? Int ?? 0) < 0 }.flatMap { CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary) }
        }
        func items() -> Int { [MenuButton.shared.button, Cup.shared.button].compactMap { $0 }.count }
        func shot(_ n: String) { let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); t.arguments = ["-x", "-R\(Int(NSScreen.main!.frame.width) - 900),0,900,420", dir + "/\(n).png"]; try? t.run(); t.waitUntilExit() }
        let bag = Store.shared.changed.sink { Engine.apply($0, Store.shared.p) }
        var p = Prefs(); p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.netOn = false; p.menuIcon = false; p.blackBar = true; p.blackRound = true; p.calendarOn = true; p.awakeIcon = false; p.batteryIcon = true
        let was = NSWorkspace.shared.desktopImageURL(for: NSScreen.main!); Store.shared.p = p; BatteryIcon.shared.update(); wait(1.5) // it is on from the start, so nothing has changed
        let s = NSScreen.main!, r = strip(); ok(r?.minY == 0 && r?.width == s.frame.width && r?.height == BlackBar.height(s) + 12, "a black strip lies behind the menu bar: \(r.map { "\($0)" } ?? "none")")
        let b = Charge.hasBattery ? 1 : 0; ok(items() == 1 && Cup.shared.button == nil, "calendar and battery share one button, no cup while it may sleep (\(items()))"); ok(!BlackBar.shared.darkText, "the menu text is white"); if b == 1 { ok(MenuButton.shared.dark == !BlackBar.shared.darkText, "a low battery takes the same color") }; ok(NSWorkspace.shared.desktopImageURL(for: s) == was, "the wallpaper was not touched")
        Awake.shared.start(0); wait(0.8); ok(Cup.shared.button?.window != nil, "kept awake: the cup appears by itself"); if b == 1 { ok(BatteryIcon.shared.info?.percent == Charge.Info.read()?.percent && MenuButton.shared.button?.accessibilityLabel()?.contains("\(BatteryIcon.shared.info!.percent) percent") == true, "the battery shows \(BatteryIcon.shared.info?.percent ?? -1)%") }
        shot("bar-live"); print(String(format: "         memory %.1f MB", memory()))
        Cup.shared.press(); wait(0.5); ok(!Awake.shared.now.on && Cup.shared.button == nil, "a click on the cup lets it sleep, and the cup goes"); Store.shared.p.awakeIcon = true; ok(Cup.shared.button != nil, "or always there, if wanted"); Store.shared.p.batteryIcon = false; Store.shared.p.blackBar = false; Store.shared.p.calendarOn = false; Store.shared.p.awakeIcon = false; wait(0.8); ok(strip() == nil && items() == 0 && BlackBar.shared.covered == 0, "everything goes when switched off"); _ = bag
    }
    static func sideCheck() {
        guard AX.trusted else { print("needs Accessibility"); exit(2) }
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!); if idle < 60 { print("skipped, the Mac is in use"); exit(3) }
        var p = Prefs(); p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.netOn = false; p.menuIcon = false; p.welcomed = true
        let bag = Store.shared.changed.sink { _ in Side.shared.changed() }; Store.shared.p = p; wait(1)
        let before = memory(), t0 = Date(), front = NSWorkspace.shared.frontmostApplication
        Side.shared.show(); let kid = Side.shared.pid
        for _ in 0..<100 where AX(pid: kid).windows.isEmpty { wait(0.05) }
        ok(AX(pid: kid).windows.count == 1, String(format: "the window opens, %.1f s", Date().timeIntervalSince(t0))); wait(1.5)
        ok(NSWorkspace.shared.frontmostApplication?.processIdentifier == kid, "and is in front")
        func find(_ el: AX, _ yes: (AX) -> Bool, _ deep: Int = 0) -> AX? { if yes(el) { return el }; if deep > 25 { return nil }; for c in el.children() { if let f = find(c, yes, deep + 1) { return f } }; return nil }
        func toggle(_ n: String) -> AX? { AX(pid: kid).windows.first.flatMap { find($0) { ($0.role == "AXCheckBox" || $0.role == "AXSwitch") && ($0.string("AXDescription") == n || $0.title == n) } } }
        if let s = toggle("Mouse") { AXUIElementPerformAction(s.el, kAXPressAction as CFString); wait(0.8); ok(Store.shared.p.mouseOn, "a switch in the window reaches the main program") } else { ok(false, "finds a switch") }
        Store.shared.p.barOn = true; wait(0.8); ok((toggle("Text bar")?.raw("AXValue") as? NSNumber)?.intValue == 1, "a change in the main program shows in the window")
        Side.shared.show(.internet); wait(3.5); ok(Side.shared.pid == kid && Side.shared.watching, "asked for again, the same window shows the page")
        var i = rusage_info_v4(); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(kid, RUSAGE_INFO_V4, $0) } }
        if let c = AX(pid: kid).windows.first?.closeButton { AXUIElementPerformAction(c.el, kAXPressAction as CFString) }; wait(1.5)
        ok(!Side.shared.open && kill(kid, 0) != 0 && !Side.shared.watching, "closing the window ends its program"); ok(Store.shared.p.mouseOn && Store.shared.p.barOn, "the settings stay")
        // Quitting it, as a logout does, ends it at once and asks the main program to quit too.
        var said = false; Side.shared.quitHere = { said = true }; Side.shared.show(); wait(2); let kid2 = Side.shared.pid
        NSRunningApplication(processIdentifier: kid2)?.terminate(); wait(1.5); ok(said && kill(kid2, 0) != 0, "quitting the window quits all of Deskhand and never holds up a logout")
        func shut() { if let c = AX(pid: Side.shared.pid).windows.first?.closeButton { AXUIElementPerformAction(c.el, kAXPressAction as CFString) }; wait(1.5) }
        said = false; Side.shared.show(); wait(2); shut(); ok(!said, "closing the window leaves Deskhand in the menu bar"); let ends = Store.shared.p.closeQuits
        Store.shared.p.closeQuits = true; Side.shared.show(); wait(2); shut(); ok(said, "or ends Deskhand, if the user chose that"); Store.shared.p.closeQuits = ends
        ok(memory() - before < 3, String(format: "memory: the window took %.0f MB, the main program went from %.1f to %.1f MB", Double(i.ri_phys_footprint) / 1_048_576, before, memory())); front?.activate(); _ = bag
    }
    static func ownCheck() {
        guard AX.trusted else { print("needs Accessibility"); exit(2) }
        let w = AppDelegate.shared.makeWindow(), was = w.frame; w.orderBack(nil); wait(1.2)
        guard let me = AX(pid: getpid()).windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { ok(false, "finds its own window"); return }
        /// How far the page itself reaches, read from a picture of it: the last column that isn't one flat color.
        func drawn() -> CGFloat {
            guard let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return 0 }
            v.cacheDisplay(in: v.bounds, to: r); let k = CGFloat(r.pixelsWide) / v.bounds.width
            if let d = r.representation(using: .png, properties: [:]) { try? d.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "deskhand-own.png")) }
            for x in stride(from: r.pixelsWide - 1, to: 0, by: -4) { var c = Set<String>(); for y in stride(from: 0, to: r.pixelsHigh, by: 4) { if let p = r.colorAt(x: x, y: y) { c.insert(String(format: "%.2f%.2f%.2f%.2f", p.redComponent, p.greenComponent, p.blueComponent, p.alphaComponent)) } }; if c.count > 1 { return CGFloat(x) / k } }
            return 0
        }
        for spot in [Spot.full, .left, .almost, .restore] {
            Snapper.shared.act(spot, on: me, offerOther: false); wait(1.2)
            let c = w.contentView?.frame.size ?? .zero, edge = drawn()
            ok(c.width == w.frame.width && edge > c.width - 60, "\(spot.label): the page fills the window, \(Int(edge)) of \(Int(w.frame.width)) wide")
        }
        ok(abs(w.frame.width - was.width) < 3 && abs(w.frame.height - was.height) < 3, "Put back gives the old size: \(w.frame.size)")
        w.orderOut(nil)
    }
    static func linksCheck() {
        let sock = socket(AF_INET, SOCK_DGRAM, 0); defer { close(sock) } // a connection of our own to look for; nothing is sent
        var to = sockaddr_in(); to.sin_len = 16; to.sin_family = UInt8(AF_INET); to.sin_port = UInt16(9).bigEndian; inet_pton(AF_INET, "192.0.2.1", &to.sin_addr)
        _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(sock, $0, 16) } }
        Store.shared.p.netNames = false
        Traffic.shared.start(); let began = Date(); var used = rusage(); getrusage(RUSAGE_SELF, &used)
        wait(6)
        let t = Process(), out = Pipe(); t.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof"); t.arguments = ["-nP", "-iTCP", "-sTCP:ESTABLISHED", "-Fn"]; t.standardOutput = out; t.standardError = FileHandle.nullDevice
        try? t.run(); let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); t.waitUntilExit()
        wait(2.2) // one more reading, so a connection made just before lsof looked is in it
        let all = Traffic.shared.links; let tcp = all.filter { $0.proto == "TCP" }
        let theirs = Set(text.split(separator: "\n").compactMap { l -> String? in
            guard let r = l.range(of: "->") else { return nil }
            let far = l[r.upperBound...].replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
            return far.hasPrefix("127.") || far.hasPrefix("::1:") || far.hasPrefix("fe80") ? nil : far
        }), ours = Set(tcp.map { "\($0.address):\($0.port)" })
        print("    \(all.count) connections, \(Set(all.map(\.app.id)).count) programs, \(all.filter { !$0.mine }.count) of the system, after \(Int(Date().timeIntervalSince(began))) s")
        ok(all.contains { $0.pid == getpid() && $0.address == "192.0.2.1" && $0.port == 9 }, "finds a connection made just now")
        let missed = theirs.subtracting(ours); ok(theirs.count > 0 && missed.isEmpty, "lists \(theirs.count - missed.count) of the \(theirs.count) open TCP connections lsof sees")
        ok(all.allSatisfy { !$0.app.name.isEmpty }, "every line has a program"); ok(all.contains { !$0.mine } && all.contains(where: \.mine), "tells the system's programs from yours")
        Traffic.shared.stop()
    }

    static func seamCheck() {
        let w = windows(); guard w.count == 2, let s = NSScreen.main else { ok(false, "two test windows"); return }
        let q = Snapper.shared.queue, was = w.map(\.frame)
        /// How many of 20 movements reach Deskhand.
        func moves() -> Int { let c = Taps.shared.heard; for i in 0..<20 { mouse(.mouseMoved, CGPoint(x: s.usable.midX + CGFloat(i * 9), y: s.usable.midY)) }; wait(0.2); return Taps.shared.heard - c }
        q.sync { _ = Snapper.shared.place(w[0], .full); w[0].el.raise() }; NSRunningApplication(processIdentifier: pid)?.activate(); SeamDrag.shared.changed(); wait(3)
        let alone = moves(); ok(alone == 0, "one window fills the screen: \(alone) of 20 mouse movements reach Deskhand")
        q.sync { _ = Snapper.shared.place(w[0], .left); _ = Snapper.shared.place(w[1], .right); w[0].el.raise(); w[1].el.raise() }
        NSRunningApplication(processIdentifier: pid)?.activate(); wait(0.5)
        SeamDrag.shared.changed(); wait(1.2); let two = moves(); ok(two > 15, "two side by side: \(two) of 20 do")
        guard let l = w[0].frame, let r = w[1].frame else { return }
        let gap = r.minX - l.maxX, y = s.usable.midY + 90; var p = CGPoint(x: (l.maxX + r.minX) / 2, y: y)
        mouse(.mouseMoved, CGPoint(x: p.x - 200, y: y)); wait(0.3); mouse(.mouseMoved, p); wait(0.5); shot("seam")
        func drag(_ dx: CGFloat, _ n: Int = 24) { mouse(.leftMouseDown, p); for i in 1...n { mouse(.leftMouseDragged, CGPoint(x: p.x + dx * CGFloat(i) / CGFloat(n), y: y)) }; mouse(.leftMouseUp, CGPoint(x: p.x + dx, y: y)); p.x += dx; wait(0.6) }
        func look(_ what: String, _ dx: CGFloat) {
            let a = w[0].frame ?? .zero, b = w[1].frame ?? .zero
            ok(abs(a.maxX - (l.maxX + dx)) < 4 && abs(b.minX - (r.minX + dx)) < 4 && abs(b.maxX - r.maxX) < 4 && a.minX == l.minX, "\(what): left ends at \(Int(a.maxX)), right starts at \(Int(b.minX))"); ok(abs(b.minX - a.maxX - gap) < 3, "the space between is still \(Int(b.minX - a.maxX))")
        }
        drag(220); look("dragging right sizes both", 220)
        drag(-400); look("dragging left sizes both", -180)
        drag(-2000, 30); let a = w[0].frame ?? .zero, b = w[1].frame ?? .zero
        ok(a.width >= 100 && abs(b.minX - a.maxX - gap) < 3, "stops at the smallest size: \(Int(a.width)) wide, no overlap")
        q.sync { _ = Snapper.shared.place(w[0], .restore) }; ok(near(w[0].frame, was[0]), "Put back still goes to the size from before snapping")
        q.sync { _ = Snapper.shared.place(w[1], .full); w[1].el.raise() }; SeamDrag.shared.changed(); wait(3); let after = moves(); ok(after == 0, "and none again afterwards (\(after))")
    }

    static func smoothCheck() {
        guard let f = windows().first?.frame else { ok(false, "test window found"); return }
        let c = CGPoint(x: f.midX, y: f.midY); mouse(.mouseMoved, c); wait(0.2)
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -2, wheel2: 0, wheel3: 0)!; e.location = c
        let points = Double(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)), want = Glide.distance(points) * (Wheel.natural ? -1 : 1)
        e.post(tap: .cghidEventTap); wait(1.2)
        let got = lines("scroll").compactMap { Double($0.dropFirst(7)) }, sum = got.reduce(0, +)
        ok(got.count >= 10, "one step of the wheel became \(got.count) small ones"); ok(abs(abs(sum) - abs(want)) <= 1, "they add up to \(sum), meant \(want)"); ok((got.first.map(abs) ?? 0) > (got.last.map(abs) ?? 9), "it slows down gently")
    }

    static func wheelCheck() {
        guard let f = windows().first?.frame else { ok(false, "test window found"); return }
        let c = CGPoint(x: f.midX, y: f.midY); mouse(.mouseMoved, c); wait(0.2)
        for _ in 0..<3 { let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -2, wheel2: 0, wheel3: 0)!; e.location = c; e.post(tap: .cghidEventTap); wait(0.1) }
        wait(0.4); print("    wheel sent -2, app got", lines("scroll"))
    }

    static func spellCheck() {
        guard let w = windows().first(where: { $0.title == "Check window 2" }), let f = w.frame else { ok(false, "test window found"); return }
        let saved = Clip.save(); defer { Clip.restore(saved) }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString("mine", forType: .string)
        let word = CGPoint(x: f.minX + 70, y: f.minY + 46); click(CGPoint(x: f.midX, y: f.maxY - 60)); wait(0.4)
        guard let field = AX(pid: pid).child("AXFocusedUIElement") else { ok(false, "text field found"); return }
        for (typed, want) in [("evvvhing", "everything"), ("recieve", "receive")] {
            field.set("AXValue", "\(typed) is fine here" as CFString); wait(0.3); click(word, times: 2); wait(0.9)
            guard let b = TextBar.shared.frame else { ok(false, "bar appears"); return }
            shot("spell-\(typed)"); let ideas = Spelling.ideas(for: typed), font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
            let wide = ideas.map { ($0 as NSString).size(withAttributes: [.font: font]).width + 24 }, all = wide.reduce(0, +) + CGFloat(ideas.count - 1)
            click(CGPoint(x: b.midX - all / 2 + wide[0] / 2, y: b.minY + 12 + 17)); wait(0.9)
            let now = field.string("AXValue") ?? ""; ok(now == "\(want) is fine here", "\(typed) becomes: \(now)")
            ok(NSPasteboard.general.string(forType: .string) == "mine", "the clipboard is as it was"); ok(!TextBar.shared.isShowing && !held(), "bar gone, no key left held")
            click(CGPoint(x: f.midX, y: f.maxY - 60)); wait(0.6)
        }
        field.set("AXValue", "lanterns is fine here" as CFString); wait(0.3); click(word, times: 2); wait(0.9); ok((TextBar.shared.frame?.height ?? 999) < 75, "a right word gets the plain bar: \(TextBar.shared.frame?.height ?? 0)")
    }
    static func textCheck() {
        guard let w = windows().first(where: { $0.title == "Check window 2" }), let f = w.frame else { ok(false, "test window found"); return }
        let saved = Clip.save(); defer { Clip.restore(saved) }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString("from the clipboard", forType: .string)
        let word = CGPoint(x: f.minX + 70, y: f.minY + 46)
        click(word, times: 2); wait(0.9)
        ok(TextBar.shared.isShowing, "bar appears after double-clicking a word"); shot("textbar")
        let s = Selection.read(near: word, pid: pid)
        ok(s?.text == "lanterns", "reads the word: \(s?.text ?? "nothing")"); ok(s?.editable == true, "knows it can be edited"); print("    word at", s?.frame ?? .zero)
        guard let b = TextBar.shared.frame else { return }
        click(CGPoint(x: b.minX + 12 + 60, y: b.minY + 12 + 17)); wait(0.6) // Copy is the second button
        ok(NSPasteboard.general.string(forType: .string) == "lanterns", "Copy button copies: \(NSPasteboard.general.string(forType: .string) ?? "")"); ok(!held(), "Command is not left held"); ok(!TextBar.shared.isShowing, "bar goes away")
        click(CGPoint(x: f.midX, y: f.maxY - 60)); wait(0.6) // starting on selected text would drag it instead
        click(word, times: 2); wait(0.9)
        // A made-up second double-click sometimes selects only the end of the word, also without Deskhand, so compare with what really was selected.
        let field = AX(pid: pid).child("AXFocusedUIElement"), full = field?.string("AXValue") ?? "", part = field?.string("AXSelectedText") ?? "?"
        if let b = TextBar.shared.frame { click(CGPoint(x: b.minX + 12 + 20, y: b.minY + 12 + 17)); wait(0.6) }
        let left = AX(pid: pid).child("AXFocusedUIElement")?.string("AXValue") ?? ""
        let cut = full.replacingOccurrences(of: part, with: "", range: full.range(of: part))
        // With a whole word macOS also takes the space that would be left over, here at the very front.
        ok(!part.isEmpty && (left == cut || cut.first == " " && left == String(cut.dropFirst())) && NSPasteboard.general.string(forType: .string) == part, "Cut button cuts “\(part)”: \(left.prefix(12))")
        click(CGPoint(x: f.midX, y: f.maxY - 60)); wait(0.6); ok(!TextBar.shared.isShowing, "a plain click shows nothing"); ok(!held(), "and no key is left held")
    }

    /// The memory it holds, as Activity Monitor counts it, in MB.
    static func memory() -> Double {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &i) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Double(i.phys_footprint) / 1_048_576
    }
    /// macOS tells about changes, nothing is looked at while nothing happens, and closing the window gives its memory back.
    /// What the black bar, calendar and keeping awake cost while nothing happens.
    /// Night light, sound and data on this Mac, each for a moment. Nothing stays changed.
    static func comfortCheck() {
        let id = CGMainDisplayID(); func mid() -> [Float] { var r = [CGGammaValue](repeating: 0, count: 256), g = r, l = r, n: UInt32 = 0; CGGetDisplayTransferByTable(id, 256, &r, &g, &l, &n); return [r[128], g[128], l[128]] }
        let was = mid(); var p = Prefs(); p.nightOn = true; p.nightStrong = 0.3; p.nightColor = 0; Store.shared.p = p; Night.shared.update(); wait(0.4); let t = Night.tint(strong: 0.3, color: 0), on = mid()
        ok((0..<3).allSatisfy { abs(on[$0] - was[$0] * Float(t[$0])) < 0.004 }, "the screen turns yellow: \(was) to \(on)"); p.nightColor = 1; Store.shared.p = p; Night.shared.update(); wait(0.3); ok(mid()[1] < on[1], "and redder"); p.nightOn = false; Store.shared.p = p; Night.shared.update(); wait(0.3); ok(zip(mid(), was).allSatisfy { abs($0 - $1) < 0.003 }, "and is as before")
        // Data: a file of a known size
        DataUse.file = URL(fileURLWithPath: NSTemporaryDirectory() + "deskhand-data.json"); try? FileManager.default.removeItem(at: DataUse.file); p.dataOn = true; Store.shared.p = p; DataUse.shared.update(); wait(2.5)
        let size = 3_000_000, c = Process(); c.executableURL = URL(fileURLWithPath: "/usr/bin/curl"); c.arguments = ["-s", "-o", "/dev/null", "-w", "%{size_download}", "https://speed.cloudflare.com/__down?bytes=\(size)"]; let o = Pipe(); c.standardOutput = o; try? c.run(); c.waitUntilExit(); let got = Int(String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)) ?? 0; wait(1)
        var fresh = false; DataUse.shared.refresh { fresh = true }; wait(2); let rows = DataUse.rows(DataUse.load(), last: 1), all = rows.reduce(0) { $0 + Int($1.down) }, mine = rows.filter { $0.app.path.contains("curl") || $0.app.name.contains("curl") || $0.down >= UInt64(max(1, got)) }
        ok(fresh && got == size && mine.contains { Int($0.down) >= size && Int($0.down) < size * 3 }, "counts a download of \(got) bytes, \(all) in all"); for r in rows.prefix(4) { print("      ", r.app.name, DataUse.text(r.down), DataUse.text(r.up)) }
        p.dataOn = false; Store.shared.p = p; DataUse.shared.update(); wait(0.5); try? FileManager.default.removeItem(at: DataUse.file)
        // Sound
        print("    may change the sound of apps:", Volumes.right); let d = Audio.output, v = Audio.volume(d), busy = Audio.processes().contains(where: Audio.plays)
        if busy { print("    sound is playing, so the outputs are left alone") } else if let v, v > 0.02 {
            let held = Store.defaults.data(forKey: Outputs.key); p.soundOn = true; Store.shared.p = p; Outputs.shared.update(); wait(1.3); _ = Audio.set(d, Audio.volumeAt, v - 0.02); wait(1.5); let uid = Audio.text(d, kAudioDevicePropertyDeviceUID); ok(abs((Outputs.kept[uid]?.volume ?? 9) - (Audio.volume(d) ?? 0)) < 0.01, "remembers the volume of this output")
            if let other = Audio.outputs().first(where: { $0 != d && Audio.volume($0) != nil }) { Audio.choose(other); wait(1); _ = Audio.set(d, Audio.volumeAt, v); Audio.choose(d); wait(2); ok(abs((Audio.volume(d) ?? 0) - (Outputs.kept[uid]?.volume ?? 9)) < 0.01, "and gives it back after another output") } else { print("    only one output here") }
            p.soundOn = false; Store.shared.p = p; Outputs.shared.update(); wait(0.3); _ = Audio.set(d, Audio.volumeAt, v); if let held { Store.defaults.set(held, forKey: Outputs.key) } else { Store.defaults.removeObject(forKey: Outputs.key) }; ok(abs((Audio.volume(d) ?? 0) - v) < 0.01, "the volume is as before")
        }
        // Only whether macOS takes the parts: without the permission it hands over silence
        let a = Process(); a.executableURL = URL(fileURLWithPath: "/usr/bin/afplay"); a.arguments = ["-v", "0", "-t", "3", "/System/Library/Sounds/Submarine.aiff"]; try? a.run(); wait(0.6)
        if let x = Audio.processes().first(where: { Audio.pid($0) == a.processIdentifier }) { let n = Audio.outputs().count, h = dh_tap_start([x], 1, Audio.text(d, kAudioDevicePropertyDeviceUID), 0.25); wait(0.3); ok(h != nil, "another app's sound can be passed on"); dh_tap_gain(h, 0.5); dh_tap_stop(h); wait(0.3); ok(Audio.outputs().count == n, "and nothing of it stays") } else { print("    the sound was over too soon") }
        p.spyOn = true; Store.shared.p = p; Spy.shared.update(); wait(0.5); print("    cameras:", Spy.all().count, "in use:", Spy.cameraOn); p.spyOn = false; Store.shared.p = p; Spy.shared.update(); wait(0.3); ok(true, "camera and microphone watch starts and stops")
    }
    static func stillCheck() {
        func wake() -> Int { var i = task_power_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_power_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &n) } }; return Int(i.task_interrupt_wakeups) }
        let bag = Store.shared.changed.sink { Engine.apply($0, Store.shared.p) }; var p = Prefs(); p.menuIcon = false; p.snapOn = false; p.mouseOn = false; p.barOn = false; p.mcOn = false; p.quitOn = false; p.netOn = false
        func rate(_ s: String) -> Double { wait(4); let w = wake(), c = clock(); wait(20); let r = Double(wake() - w) / 20; print(String(format: "    %@: %.2f wake-ups a second, %.3f%% processor, %.1f MB", s, r, Double(clock() - c) / Double(CLOCKS_PER_SEC) / 20 * 100, memory())); return r }
        p.batteryIcon = false; p.batteryUse = false; Store.shared.p = p; let off = rate("new features off"); p.batteryIcon = true; p.batteryUse = true; p.blackBar = true; p.calendarOn = true; p.awakeIcon = true; p.hogOn = true; p.lowOn = true; p.lowAt = 5; p.spyOn = true; p.soundOn = true; p.nightOn = true; p.nightStrong = 0.05; p.nightTimed = true; DataUse.file = URL(fileURLWithPath: NSTemporaryDirectory() + "deskhand-still.json"); p.dataOn = true; Store.shared.p = p; p.askKnown = Newcomer.present(); p.askOn = true; p.logOn = true; Journal.file = URL(fileURLWithPath: NSTemporaryDirectory() + "deskhand-still.log"); Store.shared.p = p; Awake.shared.start(60); let on = rate("new features on")
        ok(on < off + 0.5 + Double(Journal.shared.looks) / 20 * 4, "they cost nothing while nothing connects"); Awake.shared.stop(); Firewall.shared.stop(); print("    lists of connections read in that time:", Journal.shared.looks); try? FileManager.default.removeItem(at: Journal.file); try? FileManager.default.removeItem(at: DataUse.file); Night.shared.update(); Bright.shared.stop(); _ = bag
    }
    static func quietCheck(_ app: String) {
        func wake() -> Int { var i = task_power_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_power_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &n) } }; return Int(i.task_interrupt_wakeups) }
        var p = Prefs(); p.menuIcon = false; p.netOn = false; func m(_ s: String) { print("    \(s): \(String(format: "%.1f", memory())) MB") }
        m("start"); Store.shared.p = p; m("settings"); Taps.shared.start(); wait(0.3); m("taps"); HotKeys.shared.update(); m("keys"); TextBar.shared.update(); m("bar"); MissionControl.shared.update(); wait(0.5); m("mission"); QuitOnClose.shared.update(); wait(1); m("quit"); Pointer.shared.update(); wait(0.3); m("pointer")
        for on in [false, true, false, true] { p.snapOn = on; p.mouseOn = on; p.barOn = on; p.mcOn = on; p.quitOn = on; let o = Store.shared.p; Store.shared.p = p; Engine.apply(o, p); wait(0.2) }; ok(true, "every feature goes off and on again")
        Engine.apply(); Live.shared.refresh(); wait(0.5); m("all"); Live.shared.listen(); wait(5); m("listening");
        var n = Live.shared.refreshes, w = wake(); wait(12)
        ok(Live.shared.refreshes == n, "no routine checks in 12 seconds: \(Live.shared.refreshes - n)"); print("    wake-ups a second:", String(format: "%.1f", Double(wake() - w) / 12))
        n = Live.shared.refreshes; let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/open"); t.arguments = ["-g", "-n", app, "--args", "/dev/null", "web"]; try? t.run(); wait(2)
        ok(Live.shared.refreshes > n, "hears that an app started"); n = Live.shared.refreshes
        let c = NSRunningApplication.runningApplications(withBundleIdentifier: "com.deskhand.check"); c.forEach { kill($0.processIdentifier, SIGKILL) }; wait(1.5); ok(!c.isEmpty && Live.shared.refreshes > n, "hears that it ended")
        // The rest needs the app's own loop, which is what throws things away.
        var before = 0.0, open = 0.0, first = 0.0, t0 = 0.5
        func step(_ wait: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t0, execute: f); t0 += wait }
        step(0) { before = memory() }
        for round in 0..<3 {
            step(1) { AppDelegate.shared.showWindow() }
            for x in Page.allCases { step(0.4) { Nav.shared.page = x } }
            step(0) { open = max(open, memory()); NSApp.windows.first { $0.title == "Deskhand" }?.performClose(nil) }
            step(0.2) {}; t0 += 3
            step(0) { let m = memory(); if round == 0 { first = m }; print(String(format: "    opened %d times: %.0f MB before, %.0f with the window, %.0f after closing it", round + 1, before, open, m)); if round == 2 { ok(m < 45 && m < first + 3, "opening the window again and again doesn't add up"); exit(bad == 0 ? 0 : 1) } }
        }
        NSApp.run()
    }

    /// Processor use with nothing going on.
    static func restCheck(_ ref: AppRef) {
        func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        func measure(_ n: String, _ limit: Double) { wait(4.5); let a = used(), l = Firewall.shared.looks; wait(12); let x = (used() - a) / 12 * 100; ok(x < limit, "\(n): \(String(format: "%.2f", x))% of one core, \((Firewall.shared.looks - l) / 12) looks a second") }
        measure("every feature on", 1)
        Store.shared.p.netOn = true; Store.shared.p.blocked = [AppRef(name: "None", path: "/Applications/None.app", bundleID: "none")]; Firewall.shared.update()
        measure("a blocked app that isn't running", 1.5)
        Store.shared.p.blocked = [ref]; Firewall.shared.update()
        measure("a blocked app that is running", 4)
    }

    /// What a made-up double-click selects, with and without the bar running.
    static func wordsCheck() {
        guard let w = windows().first(where: { $0.title == "Check window 2" }), let f = w.frame else { return }
        let word = CGPoint(x: f.minX + 70, y: f.minY + 46)
        for gap in [0.6, 0.6, 1.2, 1.2] {
            click(word, times: 2); wait(0.5); print("    double-click:", Selection.read(near: word, pid: pid)?.text ?? "nothing")
            click(CGPoint(x: f.midX, y: f.maxY - 60)); wait(gap)
        }
        print("    double-click interval:", NSEvent.doubleClickInterval)
    }

    static func missionCheck() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")); wait(1.6)
        let s = MissionControl.shared.state()
        ok(!s.thumbs.isEmpty, "\(s.thumbs.count) windows found")
        guard let t = s.thumbs.first(where: { $0.title == "Check window 1" }) else { ok(false, "test window is among them"); NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")); return }
        let r = MissionControl.closeRect(t), p = CGPoint(x: r.midX, y: r.midY)
        mouse(.mouseMoved, p); wait(0.3); shot("mission")
        // Mission Control Plus has its own x in the same place and takes a real click first, so hand the click straight to Deskhand.
        ok(MissionControl.shared.down(p, alt: false) && MissionControl.shared.up(), "Deskhand takes the click on its x")
        let began = Date(); while windows().count > 1, Date().timeIntervalSince(began) < 4 { wait(0.05) }
        let took = Date().timeIntervalSince(began); ok(took < 0.8, "the window closes in \(String(format: "%.2f", took)) s"); wait(0.9)
        shot("mission-after")
        let left = windows().map(\.title)
        ok(left == ["Check window 2"], "the x closed only that window: \(left)"); ok(MissionControl.shared.showing, "Mission Control stays open")
        ok(!MissionControl.shared.state().thumbs.contains { $0.title == "Check window 1" }, "its buttons are gone")
        if let t = MissionControl.shared.state().thumbs.first(where: { $0.title == "Check window 2" }) {
            let q = MissionControl.quitRect(t); _ = MissionControl.shared.down(CGPoint(x: q.midX, y: q.midY), alt: false); _ = MissionControl.shared.up(); wait(0.8); ok(said("asked to quit") >= 1, "the quit button asks the app to quit")
        } else { ok(false, "second window still listed") }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")); wait(1.2)
        ok(!MissionControl.shared.showing, "buttons go away with Mission Control")
    }

    static func quitCheck() {
        let w = windows(); ok(w.count == 2 && QuitOnClose.windowCount(pid) == 2, "sees both windows")
        w[0].closeButton?.press(); wait(2)
        ok(QuitOnClose.shared.recent.isEmpty, "one window left: not quit")
        windows().first?.set("AXMinimized", kCFBooleanTrue); wait(1.5)
        ok(QuitOnClose.windowCount(pid) == 1 && QuitOnClose.shared.recent.isEmpty, "a minimized window counts as open")
        windows().first?.set("AXMinimized", kCFBooleanFalse); wait(1)
        let before = said("asked to quit")
        windows().first?.closeButton?.press(); wait(2.2)
        print("    windows:", QuitOnClose.windowCount(pid), "ax:", AX(pid: pid).windows.map(\.title), "server:", ScreenWindow.list([.optionAll]).filter { $0.pid == pid && $0.layer == 0 }.map { "\($0.id) \(Int($0.frame.width))x\(Int($0.frame.height)) a\($0.alpha) space \(dh_window_elsewhere($0.id))" })
        ok(QuitOnClose.windowCount(pid) == 0, "no windows left"); ok(QuitOnClose.shared.recent.count == 1, "last window closed: Deskhand asks it to quit"); ok(said("asked to quit") > before, "the app got the request (\(said("asked to quit")))")
    }
}
