import SwiftUI

/// Pictures of every page, for checking the design without touching the real app.
enum Shots {
    static var on = false
    static func links(_ app: (String) -> AppRef) -> [Link] {
        let sys = AppRef(name: "mDNSResponder", path: "/usr/sbin/mDNSResponder", bundleID: "")
        let l: [(AppRef, Bool, String, String, String?, Int, Link.State, Double, Double)] = [
            (app("/Applications/Safari.app"), true, "QUIC", "203.0.113.20", "edge-star.example.net", 443, .open, 210_000, 12_000), (app("/Applications/Safari.app"), true, "TCP", "198.51.100.7", "cdn.example.org", 443, .open, 0, 0),
            (app("/System/Applications/Mail.app"), true, "TCP", "192.0.2.44", "imap.example.com", 993, .open, 1200, 800), (app("/System/Applications/App Store.app"), true, "TCP", "203.0.113.90", "downloads.example.com", 443, .open, 2_400_000, 40_000),
            (app("/System/Applications/Music.app"), true, "TCP", "203.0.113.31", nil, 443, .open, 640_000, 9000), (app("/System/Applications/Chess.app"), true, "TCP", "198.51.100.61", "scores.example.net", 443, .stopped, 0, 0),
            (app("/System/Applications/News.app"), true, "TCP", "2001:db8::8a2e:370:7334", nil, 443, .stopped, 0, 0), (app("/System/Applications/Photos.app"), true, "TCP", "203.0.113.14", nil, 443, .starting, 0, 0),
            (app("/System/Applications/Maps.app"), true, "TCP", "198.51.100.3", "tiles.example.com", 443, .closed, 0, 0), (sys, false, "UDP", "224.0.0.251", nil, 5353, .open, 300, 0)]
        return l.enumerated().map { i, x in var k = Link(id: "\(i)", app: x.0, part: "", pid: 1, mine: x.1, proto: x.2, local: "192.0.2.10:5\(1000 + i)", address: x.3, port: x.5); k.name = x.4; k.state = x.6; k.down = x.7; k.up = x.8; k.tries = x.6 == .stopped ? 4 : 0; return k }
    }
    static func run(to dir: String) -> Never {
        on = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let s = Store.shared
        func app(_ p: String) -> AppRef { AppRef(url: URL(fileURLWithPath: p)) }
        s.p.quitNever = QuitOnClose.unityApps() + [app("/System/Applications/Music.app")]
        s.p.blocked = ["/System/Applications/Chess.app", "/System/Applications/Stocks.app", "/System/Applications/News.app"].map(app)
        Live.shared.trusted = true
        let time = Pass.make(s.p.blocked[1].id, .minutes, 14), links = Pass.make(s.p.blocked[2].id, .links, 10)
        s.p.passes = [time, links]; WindowSide.shared.fake(Facts(trusted: true, used: [links.id: 3]))
        let names = ["/System/Applications/Mail.app", "/System/Applications/Music.app", "/System/Applications/Messages.app", "/System/Applications/Maps.app", "/System/Applications/App Store.app", "/System/Applications/Photos.app", "/Applications/Safari.app", "/System/Applications/Podcasts.app"]
        Traffic.shared.fake(names.enumerated().map { i, n in Traffic.App(ref: app(n), down: [1200, 640_000, 90, 0, 2_400_000, 30_000, 210_000, 0][i], up: [800, 9000, 300, 0, 40_000, 900_000, 12_000, 0][i], total: Double(1000 - i)) }, Self.links(app))
        func shoot<V: View>(_ v: V, _ name: String, _ size: CGSize, dark: Bool) {
            let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.isReleasedWhenClosed = false
            let h = NSHostingView(rootView: v.frame(width: size.width, height: size.height)); w.contentView = h
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
            h.cacheDisplay(in: h.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            w.orderOut(nil)
        }
        NSApp.setActivationPolicy(.accessory)
        let size = CGSize(width: 1000, height: 720)
        shoot(RootView(), "0-welcome", size, dark: false)
        s.p.welcomed = true
        for (i, p) in Page.allCases.enumerated() { Nav.shared.page = p; shoot(RootView(), "\(i + 1)-\(p.rawValue)", size, dark: i % 2 == 1) }
        shoot(ZStack { Color(hex: 0x3A6EA5); VStack(spacing: 16) { BarView(buttons: Array(s.p.barButtons.prefix(6)), state: BarState(), run: { _ in }); BarView(buttons: Array(s.p.barButtons.prefix(6)), state: BarState(), run: { _ in }, over: "copy"); BarView(buttons: Array(s.p.barButtons.prefix(6)), above: false, state: BarState(), run: { _ in }, over: "search") }.scaleEffect(1.5) }, "bar-hover", CGSize(width: 760, height: 420), dark: false)
        s.p.blackBar = true; s.p.blackRound = true; s.p.calendarOn = true; s.p.calendarWeeks = true; Nav.shared.page = .menubar; shoot(RootView(), "menubar-on", size, dark: false); s.p.calendarWeeks = false
        WindowSide.shared.fake(Facts(trusted: true, awake: .init(on: true, until: Date().addingTimeInterval(3600)))); Nav.shared.page = .awake; shoot(RootView(), "awake-on", size, dark: false)
        s.p.awakeApps = [app("/System/Applications/Music.app"), app("/System/Applications/Photos.app")]; WindowSide.shared.fake(Facts(trusted: true, awake: .init(apps: ["Music"]))); shoot(RootView(), "awake-apps", size, dark: true)
        func place(_ a: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Layout.Place { .init(app: app("/System/Applications/\(a).app"), part: CGRect(x: x, y: y, width: w, height: h)) }
        s.p.layouts = [Layout(name: "Work", places: [place("Mail", 0, 0, 0.5, 1), place("Calendar", 0.5, 0, 0.5, 0.5), place("Notes", 0.5, 0.5, 0.5, 0.5)]), Layout(name: "Evening", places: [place("Music", 0, 0, 0.34, 1), place("Photos", 0.34, 0, 0.66, 1)])]; s.p.keys[s.p.layouts[0].key] = Combo(code: 0x12, mods: 0x1800)
        shoot(ScrollView { LayoutsCard().padding(20) }.background(Color.page), "layouts", CGSize(width: 780, height: 330), dark: false); shoot(ScrollView { LayoutsCard().padding(20) }.background(Color.page), "layouts-dark", CGSize(width: 780, height: 330), dark: true); s.p.layouts = []; s.p.keys = [:]
        let rel = Release(version: "2.0.0", page: URL(string: Release.home)!, file: URL(string: Release.home)!, size: 1_590_945, sha: "")
        shoot(ScrollView { VStack(spacing: 12) { ForEach(0..<6) { n in UpdateCard(up: { let u = Updater(); u.fake([.idle, .looking, .newest, .found(rel), .loading(rel, 0.6), .failed("GitHub can't be reached. Is this Mac online?", rel)][n]); return u }()) } }.padding(20) }.background(Color.page), "updates", CGSize(width: 700, height: 460), dark: false)
        typealias S = Charge.Info.Sign
        func strip(_ dark: Bool) -> some View { HStack(spacing: 14) { ForEach([(100, S.none), (88, .none), (63, .charging), (50, .none), (80, .plugged), (31, .none), (7, .none), (100, .charging)].indices, id: \.self) { n in let v = [(100, S.none), (88, .none), (63, .charging), (50, .none), (80, .plugged), (31, .none), (7, .none), (100, .charging)][n]; HStack(spacing: 4) { Text("\(v.0)%").font(Font(MenuButton.font)); if v.0 == 7 { Image(nsImage: BatteryIcon.picture(7, .none, low: true, dark: dark)) } else { Image(nsImage: BatteryIcon.picture(v.0, v.1)).renderingMode(.template) } } }; Image(systemName: "cup.and.saucer.fill") }.foregroundStyle(dark ? .white : .black).padding(10).background(dark ? .black : Color(hex: 0xDDE3EE)) }
        shoot(VStack(spacing: 0) { strip(true); strip(false) }, "battery-icons", CGSize(width: 700, height: 76), dark: false)
        UseNow.shared.fake = [("Safari", 21.4), ("Mail", 6.2), ("Photos", 4.1), ("Music", 2.3), ("Notes", 0.6)].compactMap { n, v in NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple." + (n == "Mail" ? "mail" : n)).map { .init(app: AppRef(url: $0), percent: v) } } + [BatteryUse.share(.screen, 14.2), BatteryUse.share(.macos, 5.3, inside: ["drawing the screen": 3, "Spotlight": 1]), BatteryUse.share(.memory, 3.1), BatteryUse.share(.other, 9.8)]; UseNow.shared.fake?.sort { $0.percent > $1.percent }
        func faces(_ dark: Bool) -> some View {
            let l: [MenuButton.Faces] = [.init(), .init(hand: true, battery: 80), .init(hand: true, day: 31, battery: 80, sign: .charging), .init(hand: false, day: 31), .init(hand: false, battery: 52), .init(hand: true, date: "Fri, Jan 1"), .init(hand: true, day: 31, battery: 7, low: true)]
            return HStack(spacing: 26) { ForEach(l.indices, id: \.self) { Image(nsImage: MenuButton.picture(l[$0], dark: dark)) }; Image(systemName: "cup.and.saucer.fill") }.foregroundStyle(dark ? .white : .black).padding(10).frame(maxWidth: .infinity).background(dark ? .black : Color(hex: 0xDDE3EE))
        }
        shoot(VStack(spacing: 0) { faces(true); faces(false) }, "button", CGSize(width: 760, height: 80), dark: false)
        s.p.nightOn = true; s.p.nightTimed = true; Nav.shared.page = .night; shoot(RootView(), "night-on", size, dark: false); s.p.nightOn = false; s.p.nightTimed = false
        SoundNow.shared.apps = ["Music", "Podcasts", "Chess"].map { app("/System/Applications/\($0).app") }; SoundNow.shared.outs = [.init(id: 1, name: "MacBook Pro Speakers", on: false, volume: 0.5), .init(id: 2, name: "Headphones", on: true, volume: 0.31)]; s.p.volumes = [AppVolume(app: app("/System/Applications/Chess.app"), level: 0.4)]; s.p.soundOn = true; Nav.shared.page = .sound; shoot(RootView(), "sound-on", size, dark: false); SoundNow.shared.right = .no; shoot(RootView(), "sound-no", size, dark: true); s.p.volumes = []
        SpyNow.shared.mic = [app("/System/Applications/FaceTime.app")]; SpyNow.shared.camera = true; s.p.spyOn = true; Nav.shared.page = .spy; shoot(RootView(), "spy-on", size, dark: false)
        let day = DataUse.day(Date()); var days: DataUse.Days = [:]; for (n, d, u) in [("App Store", 2_400_000_000, 9_000_000), ("Music", 640_000_000, 4_000_000), ("Photos", 90_000_000, 410_000_000), ("Mail", 31_000_000, 8_000_000), ("Maps", 12_000_000, 700_000)] as [(String, UInt64, UInt64)] { DataUse.add(&days, day, app("/System/Applications/\(n).app"), d, u) }
        s.p.dataOn = true; for k in [false, true] { shoot(DataView(days: days).padding(24).background(Color.page), k ? "data-dark" : "data", size, dark: k) }; shoot(DataView().padding(24).background(Color.page), "data-empty", size, dark: false); s.p.dataOn = false
        shoot(VStack(spacing: 12) { LowPowerCard(); DevicesCard(list: [.init(name: "Sam’s AirPods Pro", parts: [.init(name: "Left", percent: 82), .init(name: "Right", percent: 79), .init(name: "Case", percent: 40)]), .init(name: "Magic Mouse", parts: [.init(name: "", percent: 12)]), .init(name: "MX Keys", parts: [.init(name: "", percent: 65)])]); Spacer() }.padding(20).background(Color.page), "low-devices", CGSize(width: 760, height: 380), dark: false)
        Notes.shared.fake([Spy.note(.mic, app("/System/Applications/FaceTime.app")), Spy.note(.camera, nil), Hog.note(.init(app: app("/System/Applications/Chess.app"), now: 36, usual: 6))]); for k in [false, true] { shoot(ZStack { Color(hex: 0x3A6EA5); NoteCards() }, k ? "notes-dark" : "notes", CGSize(width: 420, height: 400), dark: k) }; Notes.shared.fake([])
        s.p.batteryUse = true; shoot(ScrollView { BatteryUseCard().padding(20) }.background(Color.page), "battery-use", CGSize(width: 760, height: 560), dark: false); shoot(ScrollView { BatteryUseCard(span: 0).padding(20) }.background(Color.page), "battery-use-now", CGSize(width: 760, height: 560), dark: true)
        s.p.limitOn = true; Nav.shared.page = .battery; shoot(RootView(), "battery-on", size, dark: true); s.p.limit = 60; shoot(RootView(), "battery-60", size, dark: false); s.p.limit = 80
        let all = Uninstall.apps(); Apps.shared.all = all; Apps.shared.sizes = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.id, Int64(40_000_000 * ($0 % 9 + 1))) })
        if let a = all.first { Apps.shared.picked = a; let l = "Library/"; Apps.shared.pieces = [("Preferences/\(a.bundleID).plist", 12_000, true), ("Caches/\(a.bundleID)", 88_000_000, true), ("Containers/\(a.bundleID)", nil, true), ("Application Support/\(a.name)", 4_000_000, false)].map { Uninstall.Piece(url: URL(fileURLWithPath: NSHomeDirectory() + "/" + l + $0.0), size: $0.1, sure: $0.2) }; Apps.shared.keep = Set(Apps.shared.pieces!.filter { !$0.sure }.map(\.id)) }
        Nav.shared.page = .uninstall; shoot(RootView(), "uninstall-picked", size, dark: false)
        func job(_ l: String, _ p: String, _ on: Bool, _ pid: Int32?) -> Launch.Job { .init(label: l, plist: URL(fileURLWithPath: "/tmp/\(l)"), program: p, service: false, on: on, pid: pid) }
        Jobs.shared.agents = [job("com.example.updater", "/System/Applications/App Store.app/x", true, 300), job("com.example.old", "/nowhere/x", true, nil), job("com.example.sync", "/System/Applications/Photos.app/x", false, nil)]; Jobs.shared.running = Running.read()
        Nav.shared.page = .startup; shoot(RootView(), "startup-items", size, dark: false); Jobs.shared.tab = 1; shoot(RootView(), "startup-processes", size, dark: true); Jobs.shared.tab = 0
        func bar(_ n: String, dark: Bool) { shoot(ZStack { Color.page; BarPreview().scaleEffect(1.6) }, n, CGSize(width: 760, height: 220), dark: dark) }
        bar("bar-light", dark: false); bar("bar-dark", dark: true)
        shoot(ScrollView { KeysCard(over: .constant(.left)).padding(20) }.background(Color.page), "keys", CGSize(width: 860, height: 640), dark: false)
        s.p.keys = ["left": Combo(code: 0x31, mods: 0x1A00), "center": .cleared]; KeyRecorder.shared.start("right"); KeyRecorder.shared.press(Combo(code: 8, mods: 0x100))
        shoot(ScrollView { KeysCard(over: .constant(nil)).padding(20) }.background(Color.page), "keys-changing", CGSize(width: 860, height: 700), dark: true)
        KeyRecorder.shared.press(Combo(code: 0, mods: 0x1800)); shoot(ScrollView { KeysCard(over: .constant(nil)).padding(20) }.background(Color.page), "keys-swap", CGSize(width: 860, height: 700), dark: false); KeyRecorder.shared.leave(); s.p.keys = [:]
        for (n, h) in [("orange", "#FF7A00"), ("pink", "#FFC0CB")] { s.p.accent = h; Nav.shared.page = .text; shoot(RootView(), "accent-\(n)", size, dark: false); bar("bar-\(n)", dark: false); Nav.shared.page = .general; shoot(RootView(), "accent-\(n)-dark", size, dark: true) }
        s.p.accent = Accent.first; s.p.snapSkips = [AppRef(url: URL(fileURLWithPath: "/System/Applications/Calculator.app"))]; shoot(ZStack { Color.page; VStack(alignment: .leading) { SectionTitle("Never use it in"); AppList(apps: .constant(s.p.snapSkips), empty: "") }.padding(24) }, "skips", CGSize(width: 860, height: 220), dark: false); s.p.snapSkips = []
        Nav.shared.page = .internet; shoot(RootView(), "internet-light", size, dark: false)
        Store.defaults.set(1, forKey: "netView"); shoot(RootView(), "connections-light", size, dark: false); shoot(RootView(), "connections-dark", size, dark: true); Store.defaults.set(2, forKey: "netView"); shoot(RootView(), "log-empty", size, dark: false)
        s.p.logOn = true; s.p.askOn = true; let now = Date(); func v(_ m: Double, _ a: AppRef, _ h: String, _ o: Int, _ n: Int, stop: Bool = false, inn: Bool = false) -> Visit { Visit(at: now.addingTimeInterval(-m * 60), name: a.name, path: a.path, app: a.id, host: h, port: o, proto: "TCP", stopped: stop, incoming: inn, n: n) }
        let odd = AppRef(name: "updater", path: "/Users/Shared/.cache/updater", bundleID: ""), sfr = AppRef(url: URL(fileURLWithPath: "/Applications/Safari.app"))
        let log = [v(300, sfr, "203.0.113.20", 443, 4), v(2, odd, "198.51.100.23", 4444, 31), v(9, odd, "203.0.113.77", 8080, 2), v(5, sfr, "203.0.113.20", 443, 212), v(6, sfr, "198.51.100.7", 443, 18), v(11, AppRef(name: "sshd-session", path: "/usr/libexec/sshd-session", bundleID: ""), "192.0.2.9", 22, 1, inn: true), v(14, s.p.blocked[0], "", 443, 9, stop: true)]
        func page(_ n: String, dark: Bool) { shoot(JournalView(flip: { _ in }, all: log).padding(24).background(Color.page), n, size, dark: dark) }
        page("log-light", dark: false); page("log-dark", dark: true)
        Ask.shared.fake([.init(path: "/System/Applications/Chess.app", maker: .known("Example Games, Inc."), place: "198.51.100.61:443")]); shoot(ZStack { Color(hex: 0x3A6EA5); AskCard() }, "ask-light", CGSize(width: 440, height: 210), dark: false)
        Ask.shared.fake([.init(path: odd.path, maker: .nobody), .init(path: "/b")]); shoot(ZStack { Color(hex: 0x3A6EA5); AskCard() }, "ask-dark", CGSize(width: 440, height: 210), dark: true); Ask.shared.fake([])
        Ask.shared.fake([.init(path: "/System/Applications/Chess.app", maker: .nobody, was: "Made by Example Games, Inc.")]); shoot(ZStack { Color(hex: 0x3A6EA5); AskCard() }, "ask-changed", CGSize(width: 440, height: 230), dark: false)
        Ask.shared.fake([], [.init(job: job("com.example.sync", "/System/Applications/Chess.app/Contents/x", true, 1), maker: .known("Example Games, Inc.")), .init(job: job("b", "/b", true, 1))]); shoot(ZStack { Color(hex: 0x3A6EA5); AskCard() }, "start-news", CGSize(width: 440, height: 210), dark: true); Ask.shared.fake([])
        s.p.homes = [Home(app: AppRef(url: URL(fileURLWithPath: "/System/Applications/Notes.app")), spot: .right), Home(app: AppRef(url: URL(fileURLWithPath: "/System/Applications/Calculator.app")), spot: .center)]; shoot(ZStack { Color.page; HomesCard().padding(24) }, "homes", CGSize(width: 860, height: 240), dark: false); s.p.homes = []
        var ff = WindowSide.shared.facts; ff.full = .init(on: true); WindowSide.shared.fake(ff); Nav.shared.page = .battery; shoot(RootView(), "battery-once", size, dark: false); ff.full = .init(); WindowSide.shared.fake(ff)
        Store.defaults.set(0, forKey: "netView")
        shoot(ButtonEditor(b: BarButton(kind: .url, name: "YouTube", symbol: "play.rectangle", value: "https://www.youtube.com/results?search_query={text}", custom: true)), "editor", CGSize(width: 460, height: 380), dark: false)
        for k in Pass.Kind.allCases { shoot(PassEditor(app: s.p.blocked[0], kind: k, number: 25).background(Color.page), "pass-\(k.rawValue)", CGSize(width: 400, height: 290), dark: k == .opens) }
        exit(0)
    }
}
