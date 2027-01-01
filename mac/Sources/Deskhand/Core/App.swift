import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// Things that change while the app runs but aren't settings.
final class Live: ObservableObject {
    static let shared = Live()
    @Published var trusted = AX.trusted { didSet { if !Role.window { Side.shared.tell() } } }
    @Published var rivals: [Rival] = []
    @Published var appleTiling = AppleTiling.on
    @Published var natural = Wheel.natural
    @Published var login = false

    struct Rival: Identifiable { let id: String; let name: String; let does: String }
    static let known: [Rival] = [
        .init(id: "co.highlyopinionated.swish", name: "Swish", does: "windows"), .init(id: "com.knollsoft.Rectangle", name: "Rectangle", does: "windows"),
        .init(id: "com.freemacsoft.Tiles", name: "Tiles", does: "windows"), .init(id: "com.hegenberg.BetterSnapTool", name: "BetterSnapTool", does: "windows"),
        .init(id: "com.crowdcafe.windowmagnet", name: "Magnet", does: "windows"),
        .init(id: "com.lujjjh.LinearMouse", name: "LinearMouse", does: "mouse"), .init(id: "com.pilotmoon.scroll-reverser", name: "Scroll Reverser", does: "mouse"),
        .init(id: "com.caldis.Mos", name: "Mos", does: "mouse"),
        .init(id: "com.pilotmoon.popclip", name: "PopClip", does: "text"),
        .init(id: "io.fadel.MissionControlPlus", name: "Mission Control Plus", does: "mission"),
        .init(id: "onebadidea.Swift-Quit", name: "Swift Quit", does: "quit"),
        .init(id: "pl.maketheweb.TopNotch", name: "TopNotch", does: "menubar"), .init(id: "com.apphousekitchen.aldente-pro", name: "AlDente", does: "battery"), .init(id: "software.micropixels.BatFi", name: "BatFi", does: "battery"),
        .init(id: "com.goodsnooze.vivid", name: "Vivid", does: "bright"), .init(id: "de.brightintosh.app", name: "BrightIntosh", does: "bright"),
    ]

    private(set) var refreshes = 0
    func refresh() {
        refreshes += 1
        if !Role.window { let t = AX.trusted; if t != trusted { trusted = t; Engine.apply(); waitForPermission() } } // the window is told
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let r = Self.known.filter { ids.contains($0.id) }
        if r.map(\.id) != rivals.map(\.id) { rivals = r }
        if AppleTiling.on != appleTiling { appleTiling = AppleTiling.on }
        if Wheel.natural != natural { natural = Wheel.natural }
        let l = SMAppService.mainApp.status == .enabled
        if l != login { login = l }
    }
    // MARK: macOS says when one of these changes, so nothing here is looked at over and over.

    private var tokens: [Any] = [], waiting: Timer?
    private var places: [[NSRect]] = NSScreen.screens.map { [$0.frame, $0.visibleFrame] }
    private let tiling = UserDefaults(suiteName: AppleTiling.domain as String)
    private final class Watcher: NSObject {
        let run: () -> Void
        init(_ r: @escaping () -> Void) { run = r }
        override func observeValue(forKeyPath k: String?, of o: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) { DispatchQueue.main.async(execute: run) }
    }
    func listen() {
        // Programs starting and ending, also ones without a Dock icon, which the usual notification leaves out.
        let apps = Role.window ? Watcher { Live.shared.refresh() } : Watcher { Live.shared.refresh(); MissionControl.shared.checkDock(); SeamDrag.shared.changed(); Passes.shared.apps(); Awake.shared.apps(); Homes.shared.apps() }
        NSWorkspace.shared.addObserver(apps, forKeyPath: "runningApplications", options: [], context: nil); tokens.append(apps)
        let edges = Watcher { Live.shared.refresh(); if !Role.window { EdgeDrag.shared.recheck() } }
        for k in AppleTiling.keys { tiling?.addObserver(edges, forKeyPath: k, options: [], context: nil) }; tokens.append(edges)
        // The permission counts a moment after macOS says it changed.
        for n in ["com.apple.accessibility.api", "SwipeScrollDirectionDidChangeNotification"] {
            tokens.append(DistributedNotificationCenter.default().addObserver(forName: .init(n), object: nil, queue: .main) { _ in
                for t in [0.1, 0.6, 2] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { Live.shared.refresh() } }
            })
        }
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in Live.shared.refresh() })
        if Role.window { return }
        let w = NSWorkspace.shared.notificationCenter
        tokens.append(w.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in Live.shared.refresh(); Pointer.shared.check(); Passes.shared.update(); Firewall.shared.lookAround() })
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            tokens.append(w.addObserver(forName: n, object: nil, queue: .main) { _ in SeamDrag.shared.changed() })
        }
        tokens.append(w.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in BlackBar.shared.checkText() })
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            // This also comes while the range for HDR changes, many times in a row. The bar only cares about where screens are.
            let now = NSScreen.screens.map { [$0.frame, $0.visibleFrame] }; guard now != self.places else { return }; self.places = now; if Store.shared.now.blackBar { BlackBar.shared.update() } })
        Pointer.shared.listen()
        waitForPermission()
    }
    /// Only while setting up: nobody should have to wonder whether the switch they just turned on was noticed.
    private func waitForPermission() {
        if trusted { waiting?.invalidate(); waiting = nil; return }
        guard waiting == nil, !tokens.isEmpty else { return }
        waiting = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in Live.shared.refresh() }
        waiting?.tolerance = 0.5
    }

    func quit(_ r: Rival) {
        NSRunningApplication.runningApplications(withBundleIdentifier: r.id).forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.refresh() }
    }
    func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { NSSound.beep() }
        login = SMAppService.mainApp.status == .enabled
    }
}

enum Engine {
    static func apply() {
        if AX.trusted { Taps.shared.start() }
        HotKeys.shared.update(); TextBar.shared.update(); MissionControl.shared.update(); QuitOnClose.shared.update(); Passes.shared.update(); Firewall.shared.update(); SeamDrag.shared.changed(); Pointer.shared.update()
        MenuCalendar.shared.update(); BatteryIcon.shared.update(); BatteryUse.shared.update(); Cup.shared.update(); Awake.shared.apps(); Homes.shared.apps(); StartNews.shared.update(); Charge.news(); Charge.update(); Bright.shared.update(); Night.shared.update(); PowerNews.shared.update(); LowPower.news(); Volumes.shared.update(); Outputs.shared.update(); Spy.shared.update(); DataUse.shared.update(); Journal.shared.set(Store.shared.p.logOn); DispatchQueue.main.async { BlackBar.shared.update() } // after the icons are there
    }
    static func apply(_ old: Prefs, _ new: Prefs) {
        if old.snapOn != new.snapOn || old.hotkeysOn != new.hotkeysOn || old.keys != new.keys || old.layouts.map(\.id) != new.layouts.map(\.id) || old.lead != new.lead || old.snapSkips != new.snapSkips { HotKeys.shared.update() }
        if old.homes != new.homes || old.snapOn != new.snapOn { Homes.shared.apps() }
        if old.startNews != new.startNews { StartNews.shared.update() }
        if old.pointerSpeed != new.pointerSpeed || old.mouseOn != new.mouseOn { Pointer.shared.update() }
        if !new.mouseOn || !new.smoothOn { Smooth.shared.stop() }
        if !new.snapOn || !new.seamOn { SeamDrag.shared.stop() }
        if old.snapOn != new.snapOn || old.seamOn != new.seamOn || old.gap != new.gap || old.snapSkips != new.snapSkips { SeamDrag.shared.changed() }
        if old.passes != new.passes || old.blocked != new.blocked { Passes.shared.update() }
        if old.barOn != new.barOn { TextBar.shared.update() }
        if old.mcOn != new.mcOn { MissionControl.shared.update() }
        if old.quitOn != new.quitOn { QuitOnClose.shared.update() }
        if old.netOn != new.netOn || old.blocked != new.blocked || old.passes != new.passes || old.askOn != new.askOn || old.askKnown != new.askKnown || old.logOn != new.logOn { Firewall.shared.update(); Ask.shared.update() }
        if old.logOn != new.logOn { Journal.shared.set(new.logOn) }
        if old.netOn != new.netOn || old.netStays != new.netStays || old.blocked != new.blocked { Guard.update() }
        if old.blackBar != new.blackBar || old.blackRound != new.blackRound || old.blackNotchOnly != new.blackNotchOnly { BlackBar.shared.update() }
        if old.calendarOn != new.calendarOn || old.calendarText != new.calendarText { MenuCalendar.shared.update() }
        if old.batteryIcon != new.batteryIcon { BatteryIcon.shared.update() }
        if old.batteryUse != new.batteryUse { BatteryUse.shared.update() }
        if old.awakeIcon != new.awakeIcon { Cup.shared.update() }
        if old.awakeApps != new.awakeApps { Awake.shared.apps() }
        if old.awakeScreen != new.awakeScreen { Awake.shared.again() }
        if old.limitOn != new.limitOn || old.limit != new.limit { Charge.update() }
        if old.brightOn != new.brightOn || old.brightLevel != new.brightLevel || old.brightBattery != new.brightBattery { Bright.shared.update(); PowerNews.shared.update() }
        if old.nightOn != new.nightOn || old.nightStrong != new.nightStrong || old.nightColor != new.nightColor || old.nightTimed != new.nightTimed || old.nightFrom != new.nightFrom || old.nightTo != new.nightTo { Night.shared.update() }
        if old.lowOn != new.lowOn || old.lowAt != new.lowAt { PowerNews.shared.update(); if old.lowOn { LowPower.news() } } // right after it is switched on, the helper comes first
        if old.volumes != new.volumes { Volumes.shared.update() }
        if old.soundOn != new.soundOn { Outputs.shared.update() }
        if old.spyOn != new.spyOn { Spy.shared.update() }
        if old.dataOn != new.dataOn { DataUse.shared.update() }
        if old.menuIcon != new.menuIcon { MenuButton.shared.update() }
    }
}

/// Lists kept by the apps Deskhand can stand in for.
enum Imports {
    static func paths(_ domain: String, _ key: String) -> [AppRef] {
        (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? [String] ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }.map { AppRef(url: URL(fileURLWithPath: $0)) }
    }
    static var quit: [AppRef] { paths("onebadidea.Swift-Quit", "SwiftQuitExcludedApps") }
    static var blocked: [AppRef] { paths("com.radiosilenceapp.client", "blacklist") }
    static func add(_ new: [AppRef], to list: inout [AppRef]) { for a in new where !list.contains(where: { $0.id == a.id }) { list.append(a) } }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    static let shared = AppDelegate()
    private var window: NSWindow?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        if Role.window { return } // startWindow() did what is needed
        let me = NSRunningApplication.current
        if let id = Bundle.main.bundleIdentifier, let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != me && $0.activationPolicy != .regular }) { // a window left behind ends by itself
            if let u = other.bundleURL { NSWorkspace.shared.open(u) } // brings its window up
            exit(0)
        }
        addUnity()
        Store.shared.changed.sink { Side.shared.changed(); Engine.apply($0, Store.shared.p) }.store(in: &bag)
        Live.shared.refresh()
        Engine.apply(); Awake.shared.resume()
        Guard.takeOver()
        MenuButton.shared.update()
        Live.shared.listen()
        makeMainMenu()
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !Store.shared.p.welcomed || !atLogin, !CommandLine.arguments.contains("--quiet") { showWindow(CommandLine.arguments.contains("--updated") ? .general : nil) }
    }

    /// Unity Hub and the Unity editors go on the "never quit" list by themselves, including ones installed later.
    /// An app the user took off the list stays off.
    private func addUnity() {
        var known = Set(Store.defaults.stringArray(forKey: "unityAdded") ?? [])
        for a in QuitOnClose.unityApps() where known.insert(a.id).inserted { Imports.add([a], to: &Store.shared.p.quitNever) }
        Store.defaults.set(Array(known), forKey: "unityAdded")
    }

    func applicationWillTerminate(_ n: Notification) { if Role.window { return }; Side.shared.close(); BlackBar.shared.restore(); Bright.shared.stop(); Volumes.shared.stop(); Pointer.shared.restore(); Firewall.shared.stop(); Journal.shared.finish(); BatteryUse.shared.finish(); DataUse.shared.finish() }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { Role.window ? front(nil) : showWindow(); return false }

    func showWindow(_ page: Page? = nil) { Side.shared.show(page) }

    // MARK: In the program that only shows the window

    func startWindow() {
        if let i = CommandLine.arguments.firstIndex(of: "--window"), CommandLine.arguments.count > i + 1, let p = Page(rawValue: CommandLine.arguments[i + 1]) { Nav.shared.page = p }
        makeMainMenu(); Live.shared.refresh(); Live.shared.listen()
        WindowSide.shared.ready = { self.front(nil) }
        WindowSide.shared.start()
    }
    /// Quit, from the menu or the Dock, means all of Deskhand. Never says no, or it would hold up logging out.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { if Role.window { WindowSide.shared.send(.quit); WindowSide.shared.finish() }; return .terminateNow }
    func front(_ page: Page?) {
        if let page { Nav.shared.page = page }
        if window == nil { window = makeWindow(); window?.setFrameAutosaveName("main") }
        NSApp.setActivationPolicy(.regular)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Deskhand"; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 860, height: 600); w.delegate = self
        let host = NSHostingView(rootView: RootView()); host.sizingOptions = [] // or the window grows to the height of its content
        w.contentView = host; w.setContentSize(NSSize(width: 1000, height: 700))
        w.center()
        return w
    }
    /// With the window goes the whole program, and with that every bit of memory it used.
    func windowWillClose(_ n: Notification) { guard Role.window else { return }; Traffic.shared.stop(); KeyRecorder.shared.leave(); DispatchQueue.main.async { WindowSide.shared.finish() } }

    func closeMenu() { MenuButton.shared.item?.menu?.cancelTracking() }
    /// Two windows side by side, the right one raised.
    static func glyph() -> NSImage {
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let a = NSBezierPath(roundedRect: NSRect(x: 1.75, y: 3.75, width: 6.5, height: 10.5), xRadius: 1.8, yRadius: 1.8); a.lineWidth = 1.5; a.stroke()
            NSBezierPath(roundedRect: NSRect(x: 10, y: 3, width: 7, height: 12), xRadius: 2.2, yRadius: 2.2).fill()
            return true
        }
        i.isTemplate = true
        return i
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        if m.identifier?.rawValue == "sound" { SoundMenu.fill(m); return }
        m.removeAllItems()
        func add(_ t: String, _ sel: Selector?, on: Bool? = nil, tag: Any? = nil, symbol: String? = nil, to menu: NSMenu? = nil) {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: ""); i.target = self; i.representedObject = tag
            if let on { i.state = on ? .on : .off }
            if let symbol { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            (menu ?? m).addItem(i)
        }
        if !AX.trusted { add("Finish setting up…", #selector(open(_:)), symbol: "exclamationmark.triangle"); m.addItem(.separator()) }
        if Store.shared.p.menuCalendar { m.addItem(MenuCalendar.entry(in: m)); m.addItem(.separator()) }
        if let b = BatteryIcon.shared.entry() { m.addItem(b); add("Low Power Mode", #selector(lowPower), on: LowPower.on); m.addItem(.separator()) }
        let wm = NSMenu(); for s in [Spot.left, .right, .full, .almost, .pair, .restore] { add(s.label, #selector(snap(_:)), tag: s.rawValue, to: wm) }
        wm.addItem(.separator()); let more = NSMenu()
        for s in [Spot.top, .bottom, .topLeft, .topRight, .bottomLeft, .bottomRight, .leftThird, .middleThird, .rightThird, .leftTwoThirds, .rightTwoThirds, .center, .nextScreen] {
            add(s.label, #selector(snap(_:)), tag: s.rawValue, to: more)
        }
        let mi = NSMenuItem(title: "More places", action: nil, keyEquivalent: ""); mi.submenu = more; wm.addItem(mi)
        let wi = NSMenuItem(title: "Move window", action: nil, keyEquivalent: ""); wi.submenu = wm; m.addItem(wi)
        let lm = NSMenu(); Layouts.shared.fill(lm); let li = NSMenuItem(title: "Layouts", action: nil, keyEquivalent: ""); li.submenu = lm; m.addItem(li)
        m.addItem(.separator())
        for f in Page.features { add(f.title, #selector(toggle(_:)), on: Store.shared.p[keyPath: f.key!], tag: f.rawValue) }
        m.addItem(.separator())
        let am = NSMenu(); Awake.shared.fill(am); let ai = NSMenuItem(title: "Keep awake", action: nil, keyEquivalent: ""); ai.submenu = am; ai.state = Awake.shared.now.any ? .on : .off; m.addItem(ai)
        let sm = NSMenu(); sm.delegate = self; sm.identifier = .init("sound"); let si = NSMenuItem(title: "Sound", action: nil, keyEquivalent: ""); si.submenu = sm; m.addItem(si)
        add("Night light", #selector(toggle(_:)), on: Store.shared.p.nightOn, tag: Page.night.rawValue)
        if Bright.possible { add("Extra bright", #selector(toggle(_:)), on: Store.shared.p.brightOn, tag: Page.bright.rawValue) }
        m.addItem(.separator())
        add("Open Deskhand…", #selector(open(_:)))
        add("Quit Deskhand", #selector(quit))
    }
    /// The month is only kept while the menu is open.
    func menuDidClose(_ m: NSMenu) { DispatchQueue.main.async { m.items.first { $0.view != nil }?.view = nil } }
    @objc private func lowPower() { LowPower.set(!LowPower.on) }
    @objc private func snap(_ i: NSMenuItem) { if let r = i.representedObject as? String, let s = Spot(rawValue: r) { Snapper.shared.act(s) } }
    @objc private func toggle(_ i: NSMenuItem) { if let r = i.representedObject as? String, let k = Page(rawValue: r)?.key { Store.shared.p[keyPath: k].toggle() } }
    @objc private func open(_ i: Any) { showWindow() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func makeMainMenu() {
        let main = NSMenu()
        func menu(_ t: String, _ items: [(String, Selector, String)]) {
            let i = NSMenuItem(), m = NSMenu(title: t)
            for x in items { m.addItem(withTitle: x.0, action: x.1, keyEquivalent: x.2) }
            i.submenu = m; main.addItem(i)
        }
        menu("Deskhand", [("Hide Deskhand", #selector(NSApplication.hide(_:)), "h"), ("Quit Deskhand", #selector(NSApplication.terminate(_:)), "q")])
        menu("Edit", [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        menu("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        NSApp.mainMenu = main
    }
}
