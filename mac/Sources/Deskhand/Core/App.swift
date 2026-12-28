import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// Things that change while the app runs but aren't settings.
final class Live: ObservableObject {
    static let shared = Live()
    @Published var trusted = AX.trusted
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
    ]

    func refresh() {
        let t = AX.trusted
        if t != trusted { trusted = t; Engine.apply() }
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let r = Self.known.filter { ids.contains($0.id) }
        if r.map(\.id) != rivals.map(\.id) { rivals = r }
        if AppleTiling.on != appleTiling { appleTiling = AppleTiling.on }
        if Wheel.natural != natural { natural = Wheel.natural }
        let l = SMAppService.mainApp.status == .enabled
        if l != login { login = l }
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
        HotKeys.shared.update(); TextBar.shared.update(); MissionControl.shared.update(); QuitOnClose.shared.update(); Firewall.shared.update(); Pointer.shared.update()
    }
    static func apply(_ old: Prefs, _ new: Prefs) {
        if old.snapOn != new.snapOn || old.hotkeysOn != new.hotkeysOn || old.keys != new.keys || old.lead != new.lead || old.snapSkips != new.snapSkips { HotKeys.shared.update() }
        if old.pointerSpeed != new.pointerSpeed || old.mouseOn != new.mouseOn { Pointer.shared.update() }
        if !new.mouseOn || !new.smoothOn { Smooth.shared.stop() }
        if !new.snapOn || !new.seamOn { SeamDrag.shared.stop() }
        if old.barOn != new.barOn { TextBar.shared.update() }
        if old.mcOn != new.mcOn { MissionControl.shared.update() }
        if old.quitOn != new.quitOn { QuitOnClose.shared.update() }
        if old.netOn != new.netOn || old.blocked != new.blocked { Firewall.shared.update() }
        if old.netOn != new.netOn || old.netStays != new.netStays || old.blocked != new.blocked { Guard.update() }
        if old.menuIcon != new.menuIcon { AppDelegate.shared.updateMenu() }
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
    private var item: NSStatusItem?
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let me = NSRunningApplication.current
        if let id = Bundle.main.bundleIdentifier, let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != me }) {
            if let u = other.bundleURL { NSWorkspace.shared.open(u) } // brings its window up
            exit(0)
        }
        addUnity()
        Store.shared.changed.sink { Engine.apply($0, Store.shared.p) }.store(in: &bag)
        Live.shared.refresh()
        Engine.apply()
        Guard.takeOver()
        updateMenu()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in Live.shared.refresh(); MissionControl.shared.checkDock(); Pointer.shared.check() }
        timer?.tolerance = 0.5
        makeMainMenu()
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !Store.shared.p.welcomed || !atLogin, !CommandLine.arguments.contains("--quiet") { showWindow() }
    }

    /// Unity Hub and the Unity editors go on the "never quit" list by themselves, including ones installed later.
    /// An app the user took off the list stays off.
    private func addUnity() {
        var known = Set(Store.defaults.stringArray(forKey: "unityAdded") ?? [])
        for a in QuitOnClose.unityApps() where known.insert(a.id).inserted { Imports.add([a], to: &Store.shared.p.quitNever) }
        Store.defaults.set(Array(known), forKey: "unityAdded")
    }

    func applicationWillTerminate(_ n: Notification) { Pointer.shared.restore() }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return false }

    func showWindow(_ page: Page? = nil) {
        if let page { Nav.shared.page = page }
        if window == nil { window = makeWindow(); window?.setFrameAutosaveName("main") }
        NSApp.setActivationPolicy(.regular)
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
    func windowWillClose(_ n: Notification) { Traffic.shared.stop(); DispatchQueue.main.async { self.window?.contentView = nil; self.window = nil; NSApp.setActivationPolicy(.accessory) } /* a hidden window would keep animating */ }

    func updateMenu() {
        guard Store.shared.p.menuIcon else { if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; return }
        guard item == nil else { return }
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        i.button?.image = Self.glyph()
        i.button?.toolTip = "Deskhand"
        let m = NSMenu(); m.delegate = self; i.menu = m
        item = i
    }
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
        m.removeAllItems()
        func add(_ t: String, _ sel: Selector?, on: Bool? = nil, tag: Any? = nil, symbol: String? = nil, to menu: NSMenu? = nil) {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: ""); i.target = self; i.representedObject = tag
            if let on { i.state = on ? .on : .off }
            if let symbol { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            (menu ?? m).addItem(i)
        }
        if !AX.trusted { add("Finish setting up…", #selector(open(_:)), symbol: "exclamationmark.triangle"); m.addItem(.separator()) }
        for s in [Spot.left, .right, .full, .almost, .pair, .restore] { add(s.label, #selector(snap(_:)), tag: s.rawValue) }
        let more = NSMenu()
        for s in [Spot.top, .bottom, .topLeft, .topRight, .bottomLeft, .bottomRight, .leftThird, .middleThird, .rightThird, .leftTwoThirds, .rightTwoThirds, .center, .nextScreen] {
            add(s.label, #selector(snap(_:)), tag: s.rawValue, to: more)
        }
        let mi = NSMenuItem(title: "More places", action: nil, keyEquivalent: ""); mi.submenu = more; m.addItem(mi)
        m.addItem(.separator())
        for f in Page.features { add(f.title, #selector(toggle(_:)), on: Store.shared.p[keyPath: f.key!], tag: f.rawValue) }
        m.addItem(.separator())
        add("Open Deskhand…", #selector(open(_:)))
        add("Quit Deskhand", #selector(quit))
    }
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
