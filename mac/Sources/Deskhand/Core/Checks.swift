import AppKit
import CoreAudio
import CPriv
/// Fast checks of everything that can be checked without touching the screen.
enum Checks {
    static var failed = 0, count = 0
    static func ok(_ c: Bool, _ what: String) { count += 1; if !c { failed += 1; print("FAILED: \(what)") } }
    /// Menu bar, battery, keeping awake, uninstalling, startup.
    static func newcomers() {
        ok(Newcomer.who(own: "/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/Contents/MacOS/x", boss: "/Applications/Foo.app/Contents/MacOS/Foo") == "/Applications/Foo.app", "a helper counts as its app")
        ok(Newcomer.who(own: "/System/Library/Frameworks/WebKit.framework/x", boss: "/Users/a/Downloads/New.app/Contents/MacOS/New") == "/Users/a/Downloads/New.app" && Newcomer.who(own: "/usr/bin/curl", boss: "/Applications/New.app/Contents/MacOS/n") == "/Applications/New.app", "a part of macOS working for an app counts as that app")
        ok(Newcomer.who(own: "/usr/libexec/x", boss: "/sbin/launchd") == nil && Newcomer.who(own: "/usr/bin/curl", boss: "") == nil && Newcomer.who(own: "/opt/homebrew/bin/node", boss: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal") == nil, "macOS itself, and what is typed in Terminal, is never asked about")
        ok(Newcomer.who(own: "/Users/a/.cache/updater", boss: "") == "/Users/a/.cache/updater" && Newcomer.who(own: "/usr/local/bin/y", boss: "") == "/usr/local/bin/y", "a loose program is")
        ok(Maker.read("Developer ID Application: Discord, Inc. (53Q6R32WPB)", true) == .known("Discord, Inc.") && Maker.read("Developer ID Application: Discord, Inc. (53Q6R32WPB)", false) == .nobody && Maker.read(nil, true) == .nobody && Maker.read(["Apple", "Development: "].joined(separator: " ") + "a@b.c (X)", true) == .nobody && Maker.read("Software Signing", true) == .apple, "who made it, and never an email")
        ok(Maker.of("/System/Applications/Calculator.app") == .apple && Maker.of("/nowhere") == .nobody, "reads real signatures")
        let here = Newcomer.present(); ok(here.contains { $0.hasPrefix("/Applications/") } && !here.contains { $0.contains(".app/") } && !here.contains { Newcomer.isApple($0) }, "knows what is here already: \(here.count)")
        let line = #"SK[0]: flow_entry_alloc fe "0 proc Check(67165) nx_port 2 flow_uuid 64 flags 0x130<TRACK> ipver=4,src=<IPv4-redacted>.57445,dst=<IPv4-redacted>.443,proto=0x06 mask=0x3f""#; ok(Reports.port(line) == 443 && Reports.port("x") == 0 && Reports.pids(line) == [67165], "reads the port from the kernel's line")
        // The log
        let t0 = Date(timeIntervalSince1970: 2_000_000); func v(_ ago: Double, _ a: String, _ h: String = "1.2.3.4", stop: Bool = false) -> Visit { Visit(at: t0.addingTimeInterval(-ago), name: a, path: "/\(a)", app: "/\(a)", host: h, port: 443, proto: "TCP", stopped: stop) }
        let all = [v(5000, "a"), v(200, "a"), v(100, "a", "5.6.7.8"), v(50, "b"), v(40, "a"), v(10, "b", stop: true)], g = Journal.groups(all, since: 300, now: t0)
        ok(g.map(\.id) == ["/b", "/a"] && g[1].n == 3 && g[1].visits.count == 2 && g[1].visits[0].n == 2 && g[0].stopped == 1, "groups by program and place, the latest first"); ok(g[0].new && !g[1].new && !Journal.groups(all, since: 9000, now: t0)[0].new, "new only when the log goes back further")
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; var d = Data("broken\n".utf8); for x in [v(31 * 86400, "old")] + all { d.append(try! e.encode(x)); d.append(10) }
        ok(Journal.trimmed(d, now: t0).split(separator: 10).count == 6 && Journal.trimmed(d, now: t0, most: 300).split(separator: 10).count == 3, "forgets after 30 days, drops broken lines, and stays small")
        ok(Journal.table([v(0, "=x\"y")]).contains(#""'=x""y""#), "a name can't become a formula")
        let n = Journal.read("sshd.90,,0,0,\ntcp4 *:22<->*:*,Listen,,,\ntcp4 10.0.0.2:22<->9.9.9.9:5000,Established,1,1,\nFoo.7,,1,1,\ntcp4 10.0.0.2:5100<->1.2.3.4:443,Established,1,1,\ntcp6 fd00::2.5101<->2001:db8::1.443,Established,1,1,\ntcp4 127.0.0.1:1<->127.0.0.1:2,Established,1,1,")
        ok(n.count == 3 && n[0].incoming && !n[1].incoming && n[1].pid == 7 && n[2].row.address == "2001:db8::1", "tells what came in from what went out")
        var p = Prefs(); p.askKnown = ["/x"]; ok(!Prefs().askOn && !Prefs().logOn, "both are off at first")
    }
    /// One button, low power, other batteries, night light, sound, camera, data.
    static func comfort() {
        // One button
        var p = Prefs(); let b80 = Charge.Info(percent: 80), all = MenuButton.faces(p, b80, low: false); ok(all.hand && all.battery == 80 && all.day == nil && !all.none, "the button shows Deskhand and the battery")
        p.calendarOn = true; let three = MenuButton.faces(p, b80, low: false); ok(three.day == Calendar.current.component(.day, from: Date()) && MenuButton.picture(three).size.width > MenuButton.picture(all).size.width && MenuButton.picture(all).isTemplate, "or all three, as one picture")
        ok(!MenuButton.picture(MenuButton.faces(p, Charge.Info(percent: 7), low: true), dark: true).isTemplate && MenuButton.picture(MenuButton.faces(p, Charge.Info(percent: 7), low: true)).size.width <= MenuButton.picture(three).size.width, "a low battery stays red")
        p.menuIcon = false; p.batteryIcon = false; ok(MenuButton.faces(p, b80, low: false).day != nil && MenuButton.picture(MenuButton.faces(p, b80, low: false)).size.width < 24, "or only the day"); p.calendarText = true; ok(MenuButton.faces(p, nil, low: false).date != nil, "or the date"); p.calendarOn = false; ok(MenuButton.faces(p, b80, low: false).none, "or nothing"); ok(three.words.contains("80 percent") && three.words.hasPrefix("Deskhand, Day"), "VoiceOver hears all of it: \(three.words)")
        // Low Power Mode by itself
        typealias L = LowPower.State; func low(_ s: L, _ n: Int, plug: Bool = false, on: Bool = false, want: Bool = true) -> (L, LowPower.Step) { LowPower.next(s, wanted: want, at: 30, percent: n, plugged: plug, low: on) }
        ok(low(L(), 31).1 == .none && low(L(), 30) == (L(mine: true, told: true), .on), "Low Power Mode comes at the percentage"); ok(low(L(mine: true, told: true), 20, on: true).1 == .none && low(L(mine: true, told: true), 21, plug: true) == (L(), .off), "and goes with the charger")
        ok(low(L(told: true), 20) == (L(told: true), .none), "someone who turns it off is left in peace until the next charge"); ok(low(L(), 20, on: true) == (L(told: true), .none) && low(L(told: true), 50, plug: true, on: true) == (L(), .none), "one that was on already stays on"); ok(low(L(), 10, want: false).1 == .none && low(L(mine: true, told: true), 10, on: true, want: false).1 == .off, "switched off, it lets go")
        // Bluetooth
        let bj = #"{"SPBluetoothDataType":[{"device_connected":[{"Sam’s AirPods Pro":{"device_batteryLevelLeft":"82%","device_batteryLevelRight":"79 %","device_batteryLevelCase":"40%","device_minorType":"Headphones"}},{"Speaker":{"device_minorType":"Speaker"}},{"MX Keys":{"device_batteryLevelMain":"65%","device_minorType":"Keyboard"}}],"device_not_connected":[{"Old":{"device_batteryLevelMain":"5%"}}]}]}"#, bl = Bluetooth.merge(Bluetooth.parse(Data(bj.utf8)), [.init(name: "MX Keys", parts: [.init(name: "", percent: 64)]), .init(name: "Magic Mouse", parts: [.init(name: "", percent: 12)])])
        ok(bl.map(\.name) == ["Magic Mouse", "MX Keys", "Sam’s AirPods Pro"] && bl[2].text == "Left 82%, Right 79%, Case 40%" && bl[2].least == 79 && bl[2].symbol == "airpodspro" && bl[1].text == "65%" && bl[1].symbol == "keyboard" && bl[0].symbol == "computermouse", "batteries of connected devices, each once: \(bl.map(\.text))"); ok(Bluetooth.parse(Data("x".utf8)).isEmpty, "a broken answer is none")
        ok(Bluetooth.read().allSatisfy { !$0.parts.isEmpty && $0.parts.allSatisfy { (0...100).contains($0.percent) } }, "reads what is connected here")
        ok(["airpodspro", "airpods", "airpodsmax", "keyboard", "computermouse", "headphones", "hifispeaker", "gamecontroller", "iphone", "rectangle.and.hand.point.up.left", "dot.radiowaves.left.and.right", "leaf", "video", "mic", "moon"].allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }, "every symbol exists")
        // An app that uses a lot
        let now = Date(), a = AppRef(name: "A", path: "/A.app", bundleID: "a"), c = AppRef(name: "B", path: "/B.app", bundleID: "b")
        func part(_ ago: Double, _ percent: Double, _ x: AppRef, _ s: Double = 600) -> [Drain] { let t = now.timeIntervalSince1970 - ago; return [Drain(at: t, joules: percent, full: 100, seconds: s), Drain(at: t, app: x.id, name: x.name, path: x.path, joules: percent, full: 100, seconds: s)] }
        let calm = (0..<18).flatMap { part(90_000 - Double($0) * 600, 1, a) }, hot = part(700, 6, a) + part(60, 6, a)
        if let f = Hog.find(calm + hot, now: now) { ok(f.app.id == "a" && abs(f.now - 36) < 0.5 && abs((f.usual ?? 0) - 6) < 0.5, "six times what is usual is news: \(f)"); ok(Hog.note(f).text == "About 36% an hour. Usually it is 6%", "said in plain words: \(Hog.note(f).text)") } else { ok(false, "a hog is found") }
        ok(Hog.find(calm + part(700, 1.5, a) + part(60, 1.5, a), now: now) == nil, "a little more isn't"); ok(Hog.find((0..<18).flatMap { part(90_000 - Double($0) * 600, 5, a) } + hot, now: now) == nil, "nor an app that always uses that much"); ok(Hog.find(calm + part(60, 2, a, 120), now: now) == nil, "nor two minutes"); ok(Hog.find(calm + part(700, 6, c) + part(60, 6, c), now: now)?.usual == nil && Hog.find(calm + part(700, 6, c) + part(60, 6, c), now: now)?.app.id == "b", "a new app only when it is a lot")
        // Night light
        ok(Night.tint(strong: 0, color: 0.7) == Night.none && Night.tint(strong: 1, color: 0)[1] > 0.8 && Night.tint(strong: 1, color: 1)[1] < 0.2 && Night.tint(strong: 0.5, color: 0.5)[2] == 0.55 && (0...10).allSatisfy { Night.tint(strong: 1, color: Double($0) / 10)[0] == 1 }, "night light: from yellow to red, as strong as wanted")
        ok(Night.due(23 * 60, from: 21 * 60, to: 7 * 60) && Night.due(60, from: 21 * 60, to: 7 * 60) && !Night.due(7 * 60, from: 21 * 60, to: 7 * 60) && !Night.due(12 * 60, from: 21 * 60, to: 7 * 60) && Night.due(600, from: 540, to: 660) && !Night.due(660, from: 540, to: 660) && Night.due(3, from: 5, to: 5), "its hours go over midnight")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!; let noon = cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!; ok(Night.next(noon, from: 1260, to: 420, cal) == cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 21)) && Night.next(noon, from: 1, to: 1, cal) == nil, "one look at the clock, when it changes")
        // Sound
        ok(Volumes.gain(1) == 1 && Volumes.gain(0) == 0 && Volumes.gain(0.5) == 0.25 && Volumes.gain(7) == 1, "volumes follow the ear"); var v = Prefs(); v.volumes = [AppVolume(app: a, level: 9)]; ok(Backup.tidy(v).volumes[0].level == 1 && Volumes.level("a", v) == 9 && Volumes.level("x", v) == 1, "apps without one play as usual")
        ok(Audio.outputs().allSatisfy { !Audio.text($0, kAudioDevicePropertyDeviceUID).isEmpty } && Audio.processes().count > 0, "outputs: \(Audio.outputs().map { Audio.text($0, kAudioObjectPropertyName) })")
        // Camera and microphone
        ok(Spy.camera("x Active activity attributions changed to [\"mic:com.a\", \"cam:com.apple.PhotoBooth\"]\nx Active activity attributions changed to [\"scr:com.b\"]") == "com.apple.PhotoBooth" && Spy.camera("nothing") == nil && Spy.camera("[\"cam:\"]") == nil, "reads which app has the camera"); ok(Spy.note(.camera, nil).title == "The camera was switched on" && Spy.note(.mic, a).title == "A is using the microphone", "and says so")
        // Data
        var d: DataUse.Days = [:]; let t0 = DataUse.day(now), y = DataUse.day(now.addingTimeInterval(-3 * 86400)); DataUse.add(&d, t0, a, 1000, 10); DataUse.add(&d, t0, a, 500, 0); DataUse.add(&d, y, c, 9000, 1)
        ok(DataUse.rows(d, last: 1).map(\.down) == [1500] && DataUse.rows(d, last: 7).map(\.id) == ["b", "a"] && DataUse.rows(d, last: 7)[1].up == 10, "data by app and day"); ok(DataUse.text(2_500_000) == "2.5 MB" && DataUse.text(12) == "12 bytes", "in plain sizes: \(DataUse.text(2_500_000))")
        let q = Prefs(); ok(!q.hogOn && !q.lowOn && !q.nightOn && !q.soundOn && !q.spyOn && !q.dataOn && q.volumes.isEmpty, "all of it is off at first"); ok(HotKeys.owners(q).contains(HotKeys.night) && HotKeys.name(HotKeys.night, q) == "Night light", "the night light can have a shortcut")
    }
    static func tools() {
        // Battery
        ok(dh_should_hold(false, 80, 80, false) && dh_should_hold(true, 78, 80, false) && !dh_should_hold(true, 77, 80, false) && !dh_should_hold(true, 78, 80, true) && !dh_should_hold(false, 78, 80, false) && !dh_should_hold(true, 100, 100, false) && dh_should_hold(false, 95, 60, true), "when the battery is held")
        ok(Charge.way(80, mac: true, chip: true) == .macOS && Charge.way(75, mac: true, chip: true) == .helper && Charge.way(75, mac: true, chip: false) == .none && Charge.way(90, mac: false, chip: true) == .helper && Charge.way(100, mac: false, chip: false) == .macOS, "who keeps the limit")
        typealias F = Charge.Full; let armed = F(on: true)
        ok(F().next(percent: 60, plugged: true) == F() && armed.next(percent: 60, plugged: false) == armed && armed.next(percent: 60, plugged: true) == F(on: true, begun: true), "100% once waits for the charger, then begins")
        ok(F(on: true, begun: true).next(percent: 99, plugged: true).on && F(on: true, begun: true).next(percent: 100, plugged: true) == F() && F(on: true, begun: true).next(percent: 85, plugged: false) == F(), "and ends when full, or when the charger goes")
        // Startup news
        func sj(_ f: String, _ p: String, start: Bool = true) -> Launch.Job { Launch.Job(label: "x", plist: URL(fileURLWithPath: "/Library/LaunchAgents/\(f)"), program: p, service: false, atStart: start) }
        let old = sj("a.plist", "/Applications/A.app/Contents/1.2.3/a"), known: Set<String> = [StartNews.key(old), StartNews.key(sj("b.plist", "/b", start: false))]
        ok(StartNews.fresh([old, sj("a.plist", "/Applications/A.app/Contents/1.10.0/a")], known: known).isEmpty, "an update of a known startup item is no news")
        ok(StartNews.fresh([sj("a.plist", "/tmp/evil"), sj("c.plist", "/c"), sj("b.plist", "/b"), sj("d.plist", "/d", start: false)], known: known).map(\.program) == ["/tmp/evil", "/c", "/b"], "another program, a new entry and one that now starts by itself are")
        ok(StartNews.ours(sj("com.deskhand.guard.plist", Bundle.main.bundlePath + "/Contents/MacOS/Deskhand")) && !StartNews.ours(sj("com.deskhand.guard.plist", "/tmp/Deskhand")), "Deskhand's own parts go by place, not by name")
        // Makers
        func made(_ k: String, _ n: String = "") -> Makers.Seen { .init(key: k, name: n, stamp: "") }
        ok(Makers.judge(nil, made("A")) == .fine && Makers.judge(made(""), made("A")) == .fine && Makers.judge(made(""), made("")) == .fine && Makers.judge(made("A", "Made by A, Inc."), made("A", "Made by B")) == .fine, "a new name, a first maker or none at all is no reason to worry")
        ok(Makers.judge(made("A", "Made by A"), made("B")) == .changed(from: "Made by A") && Makers.judge(made("A", "Made by A"), made("")) == .changed(from: "Made by A"), "another maker, or losing it, is")
        ok(Maker.read("/System/Applications/Chess.app").key == "Apple", "reads who signed an app")
        let mf = NSTemporaryDirectory() + "deskhandmaker\(getpid())"; try? "one".write(toFile: mf, atomically: true, encoding: .utf8); let ms = Makers.stamp(mf), dates = try? FileManager.default.attributesOfItem(atPath: mf)[.modificationDate]; usleep(20_000)
        if let h = FileHandle(forWritingAtPath: mf) { h.write(Data("two".utf8)); try? h.close() }; try? FileManager.default.setAttributes([.modificationDate: dates as Any], ofItemAtPath: mf)
        ok(ms != "" && Makers.stamp(mf) != ms && Maker.read(mf).key == "" && Makers.stamp("/nowhere") == "", "a changed file is noticed, also with the same size and date"); try? FileManager.default.removeItem(atPath: mf)
        // Homes
        var hp = Prefs(); hp.homes = [Home(app: AppRef(name: "A", path: "/A.app", bundleID: "a"), spot: .right), Home(app: AppRef(name: "A", path: "/A.app", bundleID: "a")), Home(app: AppRef(name: "B", path: "/B.app", bundleID: "b"), spot: .minimize)]
        ok(Backup.tidy(hp).homes.map(\.spot) == [.right] && Home.spots.count == 16 && Prefs().homes.isEmpty && Store.read((try? JSONEncoder().encode(hp)) ?? Data())?.homes == hp.homes, "places for apps are kept, and a damaged file can't hold odd ones")
        ok(Admin.quote("it's a \"test\" $(x)") == "'it'\\''s a \"test\" $(x)'", "names can't become commands"); ok(Admin.script(["echo \"a\\b\""], why: "x").contains("\\\"a\\\\b\\\""), "nor end the script early")
        if let i = Charge.Info.read() { ok((1...100).contains(i.percent) && (1...100).contains(i.health) && (0...80).contains(i.heat), "battery facts make sense: \(i)") }
        // Battery in the menu bar
        var bi = Charge.Info(percent: 63); ok(bi.sign == .none && bi.words(limit: 80) == "On battery", "battery: running on it"); bi.plugged = true; ok(bi.sign == .plugged && bi.words(limit: 100) == "Plugged in, not charging", "plugged in"); bi.percent = 79; ok(bi.words(limit: 80).hasSuffix("held at the limit"), "held at the limit"); bi.charging = true; ok(bi.sign == .charging && bi.words(limit: 80) == "Charging", "charging"); bi.charging = false; bi.percent = 100; ok(bi.words(limit: 100) == "Full", "full")
        ok(BatteryIcon.picture(5, .none).size == BatteryIcon.picture(88, .none).size && BatteryIcon.picture(100, .charging).size.width == 26 && BatteryIcon.picture(50, .none).isTemplate && !BatteryIcon.picture(5, .none, low: true).isTemplate && ["outline", "cap", "bolt", "bolt-mask", "plug", "plug-mask"].allSatisfy { BatteryIcon.piece($0) != nil }, "the icon is made of macOS' own pieces, keeps its size and follows the menu bar's color"); ok(BatteryIcon.time(6) == "6 min" && BatteryIcon.time(125) == "2 h 5 min", "time left in words")
        ok(Store.read(Data("{}".utf8))?.batteryIcon == true, "on for people who come from an older version")
        // What used the battery
        func bc(_ j: Double, _ alive: Double, _ g: Double = 0) -> BatteryUse.Count { .init(processor: j - g, graphics: g, alive: alive, pids: [pid_t(alive)]) }
        let c0: [UInt64: BatteryUse.Count] = [1: bc(1, 5000), 3: bc(9, 5001)], c1: [UInt64: BatteryUse.Count] = [1: bc(101, 5600, 60), 2: bc(2, 60), 4: bc(38, 70), 5: bc(70, 9000), 6: bc(10, 80)]
        let bt = BatteryUse.between(c0, c1, seconds: 600); ok(bt == [1: 100, 2: 2, 4: 38, 6: 10], "energy between two readings: a new app counts from its start, one that is older but overlooked before doesn't")
        let ax = AppRef(name: "A", path: "/A.app", bundleID: "a"), bx = AppRef(name: "B", path: "/B.app", bundleID: "b"), bday = Date(timeIntervalSince1970: 1_000_000)
        let sysw = BatteryUse.ours(AppRef(name: "WindowServer", path: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", bundleID: "")); ok(sysw.path == Part.macos.id && BatteryUse.ours(AppRef(name: "Finder", path: "/System/Library/CoreServices/Finder.app", bundleID: "com.apple.finder")).path.hasSuffix("Finder.app") && BatteryUse.ours(AppRef(name: "Mail", path: "/System/Applications/Mail.app", bundleID: "com.apple.mail")).bundleID == "com.apple.mail" && BatteryUse.ours(AppRef(name: "node", path: "/usr/local/bin/node", bundleID: "")).name == "node", "tells macOS' own programs from apps")
        let rest0 = BatteryUse.Rest(processor: 160, graphics: 20, memory: 100, screen: 200, asleep: 50)
        let dr = BatteryUse.drains(c0, c1, rest: rest0, real: nil, percent: 10, full: 10_000, seconds: 600, at: bday, fresh: true) { $0.alive == 60 ? bx : $0.alive == 80 ? sysw : ax }
        func pj(_ p: Part, _ n: String = "") -> Double { dr.first { $0.app == p.id && $0.name == n }?.joules ?? 0 }
        ok(dr[0].joules == 1000 && dr[0].fresh && dr[1].app == "a" && dr[1].joules == 138 && pj(.small) == 2 && pj(.screen) == 200 && pj(.memory) == 100 && pj(.asleep) == 50, "apps, screen, memory and sleep each have their own line")
        ok(pj(.macos, "drawing the screen") == 10 && abs(pj(.macos) - 30) < 1e-9 && abs(pj(.other) - 470) < 1e-9 && abs(dr.dropFirst().reduce(0) { $0 + $1.joules } - 1000) < 1e-9, "nothing is left out: the lines add up to everything")
        ok(BatteryUse.drains(c0, c1, rest: rest0, real: nil, percent: 0, full: 10_000, seconds: 600, at: bday, fresh: false) { _ in ax }[0].joules == 530, "the parts never use more than everything")
        // 1000 joules really used while the percentage jumped by 20, and again 1000 with no change of it
        let jump = [20.0, 0].flatMap { BatteryUse.drains(c0, c1, rest: rest0, real: 1000, percent: $0, full: 10_000, seconds: 600, at: bday, fresh: $0 > 0) { _ in ax } }, js = BatteryUse.shares(jump, span: 0)
        ok(jump[0].real == 1000 && js.total == 20 && abs(js.apps.reduce(0) { $0 + $1.percent } - 20) < 1e-9 && abs(js.apps.first { $0.name == "Screen" }!.percent - 4) < 1e-9 && abs(js.apps.first { $0.name == "A" }!.percent - 3) < 1e-9, "jumps of the percentage are shared out by what each part really used")
        let la = BatteryUse.Load(sum: 1_000_000, times: 100, now: 8, up: 50), lb = BatteryUse.Load(sum: 1_600_000, times: 130, now: 12, up: 110); ok(BatteryUse.Load.joules(la, lb) == 1200 && BatteryUse.Load.joules(la, .init(sum: 1_000_000, times: 100, now: 12, up: 60)) == 100 && BatteryUse.Load.joules(la, .init(up: 60)) == nil, "what the whole Mac used, from macOS' own sum")
        ok(BatteryUse.Light.between(4, 6, seconds: 10, off: false) == 50 && BatteryUse.Light.between(4, 0, seconds: 10, off: true) == 40 && BatteryUse.Light.between(0, 6, seconds: 10, off: false) == 60, "the light of the screen over time")
        var older = dr.map { d -> Drain in var x = d; x.at -= 5 * 86400; return x }; older += older.map { d -> Drain in var x = d; x.at += 60; return x }
        let sh = BatteryUse.shares(older + dr, span: 0, now: bday), wk = BatteryUse.shares(older + dr, span: 2, now: bday); ok(sh.total == 10 && sh.seconds == 600 && sh.apps.map(\.name) == [Part.old.title, "Screen", "A", "Memory", "While asleep", "macOS", "Small programs"] && abs(sh.apps.reduce(0) { $0 + $1.percent } - 10) < 1e-9 && sh.apps[5].note == "Mostly drawing the screen" && abs(wk.total - 30) < 1e-9, "percent of the battery, since unplugged or in a week")
        let of = [Drain(at: 5, joules: 100, full: 1000, seconds: 60, fresh: true), Drain(at: 5, app: "a", name: "A", path: "/A.app", joules: 20)]; ok(BatteryUse.shares(of, span: 0).apps.map(\.name) == [Part.old.title, "A"], "what an older version recorded says so")
        let tr = BatteryUse.trimmed(older + dr, now: bday); ok(tr.count == dr.count * 2 && abs(BatteryUse.shares(tr, span: 2, now: bday).total - wk.total) < 1e-9 && BatteryUse.shares(tr, span: 2, now: bday).apps.map(\.name) == wk.apps.map(\.name) && BatteryUse.trimmed(dr, now: bday.addingTimeInterval(31 * 86400)).isEmpty, "older days are packed by the hour, and gone after 30 days")
        ok(BatteryUse.text(0.01) == "under 0.1%" && BatteryUse.text(4.23) == "4.2%" && BatteryUse.text(9.96) == "10%", "small numbers are shown too")
        ok(!Prefs().batteryUse, "battery use is off unless wanted")
        let bn = BatteryUse.counts(); ok(bn.count > 20 && bn.values.contains { $0.pids.contains(getpid()) && $0.used > 0 } && bn.values.contains { $0.pids.contains(1) && $0.used > 0 }, "macOS tells the energy of apps and of its own programs")
        // Awake
        ok(Awake.label(90) == "1 hour 30 minutes" && Awake.label(0) == "Until I turn it off" && Awake.label(120) == "2 hours", "times in words")
        func held() -> Bool { let t = Process(), o = Pipe(); t.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); t.arguments = ["-g", "assertions"]; t.standardOutput = o; try? t.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); return String(decoding: d, as: UTF8.self).split(separator: "\n").contains { $0.contains("pid \(getpid())(") && $0.contains("Deskhand keeps this Mac awake") } }
        ok(!Awake.shared.now.on && !held(), "sleeps as usual at first"); Awake.shared.start(1); ok(Awake.shared.now.on && held(), "macOS is asked to stay awake"); Awake.shared.start(0); ok(Awake.shared.now.until == nil && held(), "and without an end"); Awake.shared.stop(); ok(!Awake.shared.now.on && !held(), "and may sleep again")
        do { // over a restart
            let a = Awake.shared, key = Awake.key; func saved() -> Data? { Store.defaults.data(forKey: key) }
            a.start(0); let forever = saved(); a.start(30); let timed = saved(), end = a.now.until; ok(forever != nil && timed != nil && forever != timed, "that it is on is remembered"); a.stop(); ok(saved() == nil, "and forgotten once it is turned off")
            Store.defaults.set(forever, forKey: key); a.resume(); ok(a.now.on && a.now.until == nil && held(), "still awake after Deskhand starts again"); a.stop()
            Store.defaults.set(timed, forKey: key); a.resume(); ok(a.now.on && end != nil && abs(a.now.until!.timeIntervalSince(end!)) < 0.01 && held(), "with the same end as before"); a.stop()
            Store.defaults.set(try? JSONEncoder().encode(Awake.State(on: true, until: Date().addingTimeInterval(-5))), forKey: key); a.resume(); ok(!a.now.any && !held() && saved() == nil, "but not when its time is up")
            Store.defaults.set(Data("x".utf8), forKey: key); a.resume(); ok(!a.now.any, "a damaged note does nothing"); Store.defaults.removeObject(forKey: key); a.resume(); ok(!a.now.any, "off stays off")
        }
        do { // turned on by hand, and a listed app is open when Deskhand starts
            let a = Awake.shared, was = Store.shared.p, real = a.open; a.open = { [("b", nil)] }; defer { a.open = real; Store.shared.p = was; a.apps() }
            a.start(0); let note = Store.defaults.data(forKey: Awake.key); a.stop(); Store.defaults.set(note, forKey: Awake.key)
            Store.shared.p.awakeApps = [AppRef(name: "Blender", path: "/B.app", bundleID: "b")]; a.open = { [] }; a.apps(); a.open = { [("b", nil)] }; a.apps(); a.resume()
            ok(a.now.on && a.now.apps == ["Blender"], "an open app doesn't make it forget"); a.open = { [] }; a.apps(); ok(a.now.on && held() && Store.defaults.data(forKey: Awake.key) != nil, "nor does its end"); a.stop()
        }
        do { // while apps are open
            var open: [(id: String?, path: String?)] = []; let a = Awake.shared, was = Store.shared.p, real = a.open; a.open = { open }; defer { a.open = real; Store.shared.p = was; a.apps() }
            Store.shared.p.awakeApps = [AppRef(name: "Blender", path: "/B.app", bundleID: "b"), AppRef(name: "Unity", path: "/U.app", bundleID: "u")]
            a.apps(); ok(!a.now.any && !held(), "listed apps that are closed change nothing"); open = [("b", nil)]; a.apps(); ok(a.now.apps == ["Blender"] && a.now.why == "While Blender is open" && held(), "one of them open keeps it awake")
            open.append((nil, "/U.app")); a.apps(); ok(a.now.why == "While Blender and Unity are open", a.now.why); a.start(5); ok(a.now.why.hasPrefix("Until ") && a.now.apps.count == 2, "a time of the user's own goes with it")
            a.stop(); ok(!a.now.any && !held(), "turning it off counts for the open apps too"); a.apps(); ok(!a.now.any, "and lasts while they stay open"); open = [("b", nil)]; a.apps(); open.append(("u", nil)); a.apps(); ok(a.now.apps == ["Unity"], "until one is opened again")
            open = []; a.apps(); ok(!a.now.any && !held(), "it may sleep once they are closed"); a.start(0); open = [("b", nil)]; a.apps(); open = []; a.apps(); ok(a.now.on && held(), "what the user turned on stays"); a.stop()
        }
        do { // extra bright
            ok(Bright.able(builtIn: true, name: "Built-in Retina Display", range: 16) && !Bright.able(builtIn: true, name: "Built-in Retina Display", range: 2) && Bright.able(builtIn: false, name: "Pro Display XDR", range: 3.2) && !Bright.able(builtIn: false, name: "LG HDR 4K", range: 5), "only for XDR screens")
            ok(Bright.lift(1.6, range: 1) == 1 && Bright.lift(1.6, range: 3.2) == 1.6 && abs(Bright.lift(1.6, range: 2) - 1.37) < 0.01 && Bright.lift(9, range: 16) == 1.6 && Bright.lift(1.2, range: 16) == 1.2, "never brighter than the screen can show")
            let line = (0..<256).map { Float($0) / 255 }, t = [line, line, line], up = t.map { $0.map { $0 * 1.5 } }, cutOff = up.map { $0.map { min($0, 1) } }
            let k15 = [1.5, 1.5, 1.5]; ok(Bright.same(up, t, k15) && Bright.same(cutOff, t, k15) && !Bright.same(t, t, k15) && Bright.same(t, t, Night.none), "knows its own color table")
            var b = Prefs(); ok(!b.brightOn, "off unless wanted"); b.brightLevel = 50; ok(Backup.tidy(b).brightLevel == 1.6, "a file can't ask for more")
            b.keys[HotKeys.bright] = Combo(code: 11, mods: 0x1800); ok(HotKeys.combo(HotKeys.bright, b) != nil && HotKeys.combo(HotKeys.bright, Prefs()) == nil && HotKeys.name(HotKeys.bright, b) == "Extra bright" && !HotKeys.isSpot(HotKeys.bright), "it can have a shortcut of its own")
        }
        // Layouts
        let lu = CGRect(x: 0, y: 25, width: 1728, height: 1050), lf = CGRect(x: 300, y: 80, width: 701, height: 503); ok(Layout.frame(Layout.part(of: lf, in: lu), in: lu) == lf, "a saved window comes back to the same point")
        let l2 = CGRect(x: 1728, y: -200, width: 1280, height: 700), lh = Layout.frame(CGRect(x: 0.5, y: 0, width: 0.5, height: 1), in: l2); ok(lh == CGRect(x: 2368, y: -200, width: 640, height: 700), "a half is a half on another screen")
        ok([CGRect(x: 40, y: 40, width: 1, height: 1), CGRect(x: -40, y: -9, width: 30, height: 30), CGRect(x: 0, y: 0, width: 0, height: 0)].allSatisfy { let f = Layout.frame($0, in: lu); return lu.intersection(f).width >= 30 && f.minY >= 25 && f.minY < 1050 }, "nothing ends up out of reach")
        ok(Layout.match(["b", "a", "x"], ["a", "q", "b"]) == [2, 0, 1] && Layout.match([""], ["z"]) == [0] && Layout.match(["a", "b"], ["b"]) == [nil, 0] && Layout.match(["a"], []) == [nil], "windows find their place by title, then by order")
        ok(Layout.match(["a", "a", ""], ["a", "a", "a", "c"]) == [0, 1, 2], "same titles don't share a window"); ok(Layout.freeName([Layout(name: "Layout 1", places: []), Layout(name: "Work", places: [])]) == "Layout 2", "new ones get a name")
        var lp = Prefs(); let lay = Layout(name: "Work", places: [.init(app: AppRef(name: "A", path: "/A.app", bundleID: "a"), title: "t", part: CGRect(x: 0, y: 0, width: 0.5, height: 1), screen: "s")]); lp.layouts = [lay]; lp.keys[lay.key] = Combo(code: 0x31, mods: 0x1800)
        ok(HotKeys.combo(lay.key, lp)?.label == "⌃⌥Space" && HotKeys.twin("left", Combo(code: 0x31, mods: 0x1800), lp) == lay.key && HotKeys.name(lay.key, lp) == "Work" && HotKeys.twin(lay.key, HotKeys.combo(.left, lp)!, lp) == "left", "layouts share the shortcuts fairly")
        if let d = try? JSONEncoder().encode(lp) { ok(Store.read(d) == lp, "layouts are saved") }; lp.layouts[0].places[0].part.size.width = 1e9; ok(Backup.tidy(lp).layouts.isEmpty, "a broken one in a file is left out")
        // Updates
        ok(Release.newer("1.10.0", than: "1.9.2") && Release.newer("2.0", than: "1.9.9") && !Release.newer("1.9.0", than: "1.9.0") && !Release.newer("1.9", than: "1.9.0") && !Release.newer("1.8.2", than: "1.9.0"), "which version is newer")
        func gh(_ tag: String, _ url: String, _ sha: String) -> Release? { Release.read(Data(#"{"tag_name":"\#(tag)","assets":[{"name":"x-windows-x64.exe"},{"name":"Deskhand-2.0.0-mac-apple-silicon.dmg","size":9,"digest":"\#(sha)","browser_download_url":"\#(url)"}]}"#.utf8)) }
        let gu = Release.home + "download/v2.0.0/Deskhand-2.0.0-mac-apple-silicon.dmg", gs = "sha256:" + String(repeating: "a", count: 64)
        ok(gh("v2.0.0", gu, gs)?.version == "2.0.0" && gh("v2.0.0", "https://example.com/a.dmg", gs) == nil && gh("v2.0.0", gu, "") == nil && gh("latest", gu, gs) == nil && Release.read(Data("{}".utf8)) == nil, "only takes Deskhand's own files, with a fingerprint")
        // Calendar
        do {
            let p = Prefs(), m = NSMenu(); ok(p.menuCalendar && !p.calendarOn, "the calendar is in Deskhand's menu, and not on the button"); AppDelegate.shared.menuNeedsUpdate(m)
            let v = m.items.first { $0.view != nil }, w = m.items.first { $0.title == "Move window" }?.submenu; ok(v?.view.map { $0.frame.width > 240 && $0.frame.height > 250 } == true, "the month is in the menu"); ok(w?.items.first?.title == Spot.left.label && w?.items.contains { $0.title == "More places" } == true && !m.items.contains { $0.title == Spot.left.label }, "the places for windows are all in one submenu")
        }
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; c.firstWeekday = 1; let mar = c.date(from: DateComponents(year: 2026, month: 3, day: 15))!
        let days = Month(mar, c).days(c); ok(days.count == 42 && c.component(.weekday, from: days[0]) == 1 && Set(days).count == 42 && days.allSatisfy { c.component(.hour, from: $0) == 0 }, "a month with a clock change has every day once")
        c.firstWeekday = 2; ok(c.component(.weekday, from: Month(mar, c).days(c)[0]) == 2 && Month.names(c).count == 7, "weeks can start on Monday"); ok(c.component(.month, from: Month(mar, c).moved(-3, c).first) == 12, "back over New Year")
        // Black menu bar
        let s = BlackBar.shape(width: 100, bar: 30, round: 10); ok(s.contains(CGPoint(x: 50, y: 25)) && s.contains(CGPoint(x: 0.5, y: 9)) && !s.contains(CGPoint(x: 50, y: 5)) && !s.contains(CGPoint(x: 9, y: 2)), "bar with round corners below"); ok(BlackBar.shape(width: 100, bar: 30, round: 0).boundingBox == CGRect(x: 0, y: 0, width: 100, height: 30), "bar without")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deskhand-checks-\(getpid())"), fm = FileManager.default; defer { try? fm.removeItem(at: dir) }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true); let pic = dir.appendingPathComponent("p.png")
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!; for x in 0..<60 { for y in 0..<60 { r.setColor(NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1), atX: x, y: y) } }; try? r.representation(using: .png, properties: [:])!.write(to: pic)
        if let u = BlackBar.copy(pic, size: CGSize(width: 160, height: 100), bar: 20, to: dir), let o = NSBitmapImageRep(data: (try? Data(contentsOf: u)) ?? Data()) { ok(o.pixelsWide == 160 && o.pixelsHigh == 100 && o.colorAt(x: 80, y: 5)!.brightnessComponent < 0.05 && o.colorAt(x: 80, y: 40)!.brightnessComponent > 0.95, "wallpaper copy is black on top only") } else { ok(false, "wallpaper copy") }
        ok(BlackBar.copy(dir.appendingPathComponent("none.mov"), size: CGSize(width: 10, height: 10), bar: 2, to: dir) == nil, "a video is left alone")
        // Uninstall: what belongs to an app
        func app(_ n: String, _ id: String) -> Uninstall.App { var a = Uninstall.App(url: URL(fileURLWithPath: "/Applications/\(n).app"), name: n, bundleID: id); a.names = [n.lowercased()]; return a }
        let ch = app("Lantern", "com.maker.lantern"), beta: Set = ["com.maker.lantern.beta"]
        for f in ["com.maker.lantern", "com.maker.lantern.plist", "com.maker.lantern.helper.plist", "AB12CD34EF.com.maker.lantern", "group.com.maker.lantern.shared", "com.maker.lantern.savedState", "com.maker.lantern.1234-5678.plist", "com.maker.Lantern"] { ok(Uninstall.fits(f, ch) == .sure, "\(f) belongs to it") }
        for f in ["com.maker.lanterns", "com.maker.lanternpro.plist", "com.maker", "com.other.lantern", "Lanterns", "com.maker.lanter", "xcom.maker.lantern"] { ok(Uninstall.fits(f, ch) == nil, "\(f) does not") }
        ok(Uninstall.fits("com.maker.lantern.beta.plist", ch, others: beta) == nil && Uninstall.fits("com.maker.lantern.plist", ch, others: beta) == .sure, "another version keeps its files"); ok(Uninstall.fits("Lantern", ch) == .likely && Uninstall.fits("Lantern", ch, otherNames: ["lantern"]) == nil && Uninstall.fits("Music", app("Music", "x.y.z")) == nil, "the same name is only a guess")
        ok(Uninstall.fits("com.apple.finder.plist", app("Odd", "")) == nil && Uninstall.fits("com.plist", app("Odd", "com")) == nil, "an app without a proper ID matches nothing")
        let lib = URL(fileURLWithPath: "/Library/Caches"); ok(!Uninstall.allowed(lib, ch) && !Uninstall.allowed(URL(fileURLWithPath: "/Library"), ch) && !Uninstall.allowed(URL(fileURLWithPath: "/Library/Caches/../../etc"), ch) && !Uninstall.allowed(URL(fileURLWithPath: "/etc/hosts"), ch) && !Uninstall.allowed(fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents/x"), ch) && Uninstall.allowed(lib.appendingPathComponent("x"), ch) && Uninstall.allowed(ch.url, ch), "only its own places are ever touched")
        ok(Uninstall.app(URL(fileURLWithPath: "/System/Applications/Mail.app")) == nil && Uninstall.app(URL(fileURLWithPath: "/etc/hosts")) == nil, "apps of macOS are not offered")
        // The whole way, with an app made up for this
        let real = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches"), tag = "com.deskhandcheck.lamp\(getpid())", home = dir.appendingPathComponent("home"), au = dir.appendingPathComponent("Lamp\(getpid()).app")
        try? fm.createDirectory(at: au.appendingPathComponent("Contents"), withIntermediateDirectories: true); (["CFBundleIdentifier": tag, "CFBundleName": "Lamp"] as NSDictionary).write(to: au.appendingPathComponent("Contents/Info.plist"), atomically: true)
        for p in ["Library/Preferences/\(tag).plist", "Library/Preferences/com.other.plist", "Library/Application Support/deskhandcheck/lamp\(getpid())/a", "Library/Application Support/deskhandcheck/other/a", "Library/Logs/Lamp\(getpid())/log"] { let u = home.appendingPathComponent(p); try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data(count: 9000).write(to: u) }
        if let a = Uninstall.apps(in: [dir]).first(where: { $0.bundleID == tag }) {
            let l = Uninstall.leftovers(of: a, among: [a], in: Uninstall.places(home: home).filter { $0.path.hasPrefix(home.path) })
            ok(l.map(\.url.lastPathComponent).sorted() == ["Lamp\(getpid())", "lamp\(getpid())", "\(tag).plist"].sorted(), "finds exactly its files: \(l.map(\.url.path))"); ok(l.filter { !$0.sure }.map(\.url.lastPathComponent) == ["Lamp\(getpid())"] && l.allSatisfy { $0.size ?? 0 > 0 }, "the guess is marked, sizes are known")
            var copy = a; copy.url = dir.appendingPathComponent("old/Lamp.app"); let two = Uninstall.leftovers(of: a, among: [a, copy], in: Uninstall.places(home: home).filter { $0.path.hasPrefix(home.path) })
            ok(two.count >= 2 && two.allSatisfy { !$0.sure }, "with a second copy its files stay unless ticked")
            let rule = [(id: tag, prefix: "/Applications/Lamp.app")]; ok(Firewall.named(a.url.path + "/Contents/MacOS/Lamp", in: rule) == tag && Firewall.named("/Applications/Lamp.app/Contents/x", in: rule) == tag && Firewall.named("/Applications/Other.app/Contents/x", in: rule) == nil && Firewall.named(a.url.path + "/Contents/MacOS/Lamp", in: [(id: "/usr/x", prefix: "/usr/x")]) == nil, "a copy somewhere else is blocked too")
            let extra = real.appendingPathComponent(tag); try? fm.createDirectory(at: extra, withIntermediateDirectories: true); var asked = 0
            let d = Uninstall.remove(a, [extra, URL(fileURLWithPath: "/etc/hosts")], ask: { _, _ in asked += 1; return nil })
            ok(d.moved.count == 2 && !fm.fileExists(atPath: a.url.path) && !fm.fileExists(atPath: extra.path) && d.left.map(\.path) == ["/etc/hosts"] && asked == 0, "moved to the Trash, nothing else: \(d)"); ok(d.moved.allSatisfy { fm.fileExists(atPath: $0.to.path) }, "and still there")
            ok(Uninstall.undo(d).isEmpty && fm.fileExists(atPath: a.url.path) && fm.fileExists(atPath: extra.path), "and put back"); try? fm.removeItem(at: extra)
        } else { ok(false, "finds the app") }
        let mine = Uninstall.apps(); ok(!mine.isEmpty && !mine.contains { $0.bundleID == "com.deskhand.Deskhand" || $0.url.resolvingSymlinksInPath().path.hasPrefix("/System") }, "real apps: \(mine.count)")
        // Startup
        ok(Launch.disabled("disabled services = {\n\t\"com.a.b\" => disabled\n\t\"com.c\" => enabled\n\t\"d\" => true\n}") == ["com.a.b", "d"], "reads what is off"); ok(Launch.running("x = {\n services = {\n  412  -  com.a.b\n  0  (pe)  com.c\n }\n 99 - no\n}") == ["com.a.b": 412], "reads what runs")
        let jl = Launch.job(URL(fileURLWithPath: "/x.plist"), ["Label": "a", "ProgramArguments": ["/Applications/Foo.app/Contents/x", "-y"], "KeepAlive": true], service: false); ok(jl?.app?.path == "/Applications/Foo.app" && jl?.atStart == true && jl?.missing == true && Launch.job(URL(fileURLWithPath: "/x"), [:], service: false) == nil, "reads a job")
        // Processes
        let g = Running.groups(Running.parse("  12   501   1.5  2048 /Applications/Foo Bar.app/Contents/MacOS/Foo\n 13 501 2.0 1024 /Applications/Foo Bar.app/Contents/Helper\n 1 0 0.0 99 /sbin/launchd\nbroken\n")); ok(g.count == 2 && g.first { $0.name == "Foo Bar" }?.memory == 3072 * 1024 && g.first { $0.name == "launchd" }?.mayQuit == false, "helpers count with their app")
        let live = Running.read(); ok(live.contains { $0.system } && live.flatMap(\.procs).allSatisfy { !$0.path.hasPrefix("/usr/libexec") || $0.system } && live.count > 20 && live.flatMap(\.procs).contains { $0.pid == getpid() } && live.first { $0.procs.contains { $0.pid == getpid() } }?.mayQuit == false, "reads what runs now, and never quits itself")
        let sl = Process(); sl.executableURL = URL(fileURLWithPath: "/bin/sleep"); sl.arguments = ["50"]; try? sl.run(); usleep(200_000); if let one = Running.read().first(where: { $0.procs.contains { $0.pid == sl.processIdentifier } }) { Running.quit(one, force: false) }; usleep(300_000); ok(!sl.isRunning, "a program can be quit"); if sl.isRunning { sl.terminate() }
    }
    static func run() -> Never {
        let a = CGRect(x: 0, y: 33, width: 1728, height: 1024)
        let l = Spot.left.frame(in: a, gap: 6)!, r = Spot.right.frame(in: a, gap: 6)!, f = Spot.full.frame(in: a, gap: 6)!
        ok(abs(r.minX - l.maxX - 6) <= 1, "halves have one gap between them (\(r.minX - l.maxX))")
        ok(abs(l.minX - 6) <= 1 && abs(a.maxX - r.maxX - 6) <= 1, "outer gap"); ok(a.contains(f), "full stays above the Dock")
        ok(Spot.full.frame(in: a, gap: 0) == a, "no gap fills exactly")
        for s in Spot.allCases where s.part != nil { ok(a.insetBy(dx: -1, dy: -1).contains(s.frame(in: a, gap: 0)!), "\(s) on screen") }
        ok(Spot.swipe(right: 3, up: 60, downMinimizes: false) == .full, "swipe up"); ok(Spot.swipe(right: 0, up: -60, downMinimizes: false) == .restore, "swipe down")
        ok(Spot.swipe(right: 0, up: -60, downMinimizes: true) == .minimize, "swipe down minimizes")
        ok(Spot.swipe(right: -70, up: 5, downMinimizes: false) == .left, "swipe left"); ok(Spot.swipe(right: 70, up: -9, downMinimizes: false) == .right, "swipe right")
        ok(Spot.swipe(right: 50, up: 50, downMinimizes: false) == .topRight, "swipe corner"); ok(Spot.swipe(right: -50, up: -50, downMinimizes: false) == .bottomLeft, "swipe corner 2")
        ok(Spot.swipe(right: 5, up: 9, downMinimizes: false) == nil, "tiny swipe does nothing")
        let sc = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        ok(Spot.edge(CGPoint(x: 0, y: 500), screen: sc) == .left && Spot.edge(CGPoint(x: 1727, y: 500), screen: sc) == .right, "edges")
        ok(Spot.edge(CGPoint(x: 800, y: 0), screen: sc) == .full && Spot.edge(CGPoint(x: 2, y: 5), screen: sc) == .topLeft && Spot.edge(CGPoint(x: 900, y: 500), screen: sc) == nil, "edges 2")

        let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0)!
        let p0 = e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), f0 = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        Wheel.turn(e)
        ok(e.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 3, "wheel lines turned"); ok(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -p0, "wheel points turned"); ok(abs(e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) + f0) < 0.01, "wheel fraction turned")

        do { var w = Prefs(); let x = AppRef(name: "X", path: "/X.app", bundleID: "x"); w.askOn = true; w.block(x); w.free(x); ok(w.askKnown == ["/X.app"] && w.blocked.isEmpty, "letting an app online answers the question"); w = Prefs(); w.free(x); ok(w.askKnown.isEmpty && !w.waits(x), "and is noted only while asking"); w.askOn = true; ok(w.waits(x) && !w.waits(AppRef(name: "S", path: "/System/Applications/Mail.app", bundleID: "m")), "a new app shows as waiting"); w.block(x); ok(!w.waits(x) && w.isCut(x), "and as blocked after a no") }
        func sel(_ t: String, edit: Bool = false) -> Selection { Selection(text: t, frame: .zero, editable: edit, element: nil) }
        ok(sel("https://example.com/a?b=1").link != nil && sel("example.com").link != nil, "links found"); ok(sel("hello there").link == nil && sel("hello").link == nil, "plain text is no link")
        ok(TextBar.buttons(for: sel("hi"), canPaste: true).map(\.id) == ["copy", "search", "translate"], "read-only text: no cut or paste")
        ok(TextBar.buttons(for: sel("hi", edit: true), canPaste: false).map(\.id) == ["cut", "copy", "search", "translate"], "empty clipboard: no paste")
        ok(TextBar.buttons(for: sel("hi", edit: true), canPaste: true).map(\.id).prefix(3) == ["cut", "copy", "paste"], "editable: all three")
        ok(TextBar.address("https://x.com/?q={text}", "a&b c#é")?.absoluteString == "https://x.com/?q=a%26b%20c%23%C3%A9", "text is escaped"); ok(TextBar.address("example.com/{text}", "a")?.scheme == "https", "https added")
        ok(TextBar.recase("hello world", .title) == "Hello World", "title case")
        for (typed, want) in [("evvvhing", "everything"), ("Evvvhing", "Everything"), ("teh", "the"), ("recieve", "receive"), ("tommorow", "tomorrow"), ("definately", "definitely"), ("becuase", "because"), ("wierd ", "weird"), ("seperate,", "separate"), ("beautful", "beautiful")] {
            let t = Date(), got = Spelling.ideas(for: typed); ok(got.first == want && got.count <= 3, "\(typed) → \(got.joined(separator: ", ")) (\(Int(Date().timeIntervalSince(t) * 1000)) ms)")
        }
        for right in ["everything", "hello", "iPhone", "don’t", "London", "two words", "a@b.com", "/usr/bin", "12345", "x", "", "my_name", "zzqxjkvw"] { let got = Spelling.ideas(for: right); ok(got.isEmpty, "nothing to suggest for “\(right)”: \(got)") }
        ok(Spelling.languages(["en-US", "pt-BR", "de-AT", "xx"], ["de", "en", "fr", "pt_BR"]) == ["en", "pt_BR", "de"], "only languages someone chose")
        ok(Spelling.word(in: " (teh), ").map { $0.before + "the" + $0.after } == " (the), ", "what is around the word stays"); ok(Spelling.cased("the", like: "TEH") == "THE" && Spelling.cased("Paris", like: "paris") == "Paris", "capitals stay")

        var p = Prefs(); p.quitNever = [AppRef(name: "Unity Hub", path: "/Applications/Unity Hub.app", bundleID: "com.unity3d.unityhub")]
        ok(!QuitOnClose.shouldQuit("com.unity3d.unityhub", path: "", p), "Unity Hub is kept"); ok(QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "others quit"); ok(!QuitOnClose.shouldQuit("com.apple.finder", path: "", p), "Finder is kept")
        p.quitOnlyListed = true; ok(!QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "only listed"); p.quitOnly = [AppRef(name: "T", path: "/x", bundleID: "com.apple.TextEdit")]; ok(QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "listed quits")
        p.quitOn = false; ok(!QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "off is off")

        ok(Firewall.matches("/Applications/A.app/Contents/MacOS/A", "/Applications/A.app") && !Firewall.matches("/Applications/A.app2/x", "/Applications/A.app"), "path match"); ok(!Firewall.matches("", "/Applications/A.app"), "unknown path is not blocked")
        func entry(_ who: String) -> [pid_t] { Reports.pids("2026 Df kernel[0:3e02828] SK[6]: flow_entry_alloc               fe \"0 proc \(who) nx_port 3 flow_uuid F6 (7)") }
        ok(entry("ip(50316)") == [50316] && entry("com.apple.WebKit(50742)Check") == [50742] && entry("My App (2)(50316)").contains(50316) && entry("kernel_task(0)claude") == [] && Reports.pids("mDNSResponder[478:3e] [R1] getaddrinfo start -- flags: 0xC, client pid: 50234 (com.apple.WebKi), de") == [50234] && Reports.pids("Timestamp Ty Process[PID:TID]") == [], "reads who connects from the system's reports")
        ok(Firewall.isLoopback(Data([16, 2, 0, 80, 127, 0, 0, 1])) && !Firewall.isLoopback(Data([16, 2, 0, 80, 8, 8, 8, 8])), "loopback")
        ok(Traffic.parse("Google Chrome H.812,,5120,900,")?.pid == 812 && Traffic.parse("time,,bytes_in,bytes_out,") == nil, "nettop line")

        let t = MissionControl.Thumb(title: "Doc", frame: CGRect(x: 0, y: 0, width: 300, height: 200), index: 0)
        ok(MissionControl.match(t, [("Doc", CGRect(x: 0, y: 0, width: 900, height: 600), "A"), ("Other", CGRect(x: 0, y: 0, width: 900, height: 600), "B")]) == [0], "thumb by title")
        ok(MissionControl.match(t, [("Doc", CGRect(x: 0, y: 0, width: 600, height: 600), "A"), ("Doc", CGRect(x: 0, y: 0, width: 900, height: 600), "A")]) == [1], "thumb by shape")
        ok(MissionControl.match(t, [("Doc", CGRect(x: 0, y: 0, width: 900, height: 600), "A"), ("Doc", CGRect(x: 9, y: 0, width: 900, height: 600), "A")]).count == 2, "twins are not guessed")
        ok(MissionControl.match(t, [("Other", CGRect(x: 0, y: 0, width: 900, height: 600), "A")]).isEmpty, "stranger is left alone")

        // The line between two windows
        func win(_ i: UInt32, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, covers: Bool = false) -> (win: Seam.Win, covers: Bool) { (Seam.Win(id: i, pid: 1, frame: CGRect(x: x, y: y, width: w, height: h)), covers) }
        let left = win(1, 6, 39, 855, 1012), right = win(2, 867, 39, 855, 1012), mid = CGPoint(x: 864, y: 500)
        let sm = Seam.find(at: mid, in: [left, right], gap: 6)
        ok(sm?.upright == true && sm?.first.map(\.id) == [1] && sm?.second.map(\.id) == [2], "the line between two halves is found"); ok(Seam.find(at: CGPoint(x: 700, y: 500), in: [left, right], gap: 6) == nil, "not inside a window")
        ok(Seam.find(at: CGPoint(x: 864, y: 42), in: [left, right], gap: 6) == nil, "corners are left alone"); ok(Seam.find(at: mid, in: [win(9, 700, 300, 400, 400), left, right], gap: 6) == nil, "a window lying over the line keeps the click")
        ok(Seam.find(at: mid, in: [win(8, 800, 480, 200, 60, covers: true), left, right], gap: 6) == nil, "so does a menu"); ok(Seam.find(at: mid, in: [left, win(2, 867, 300, 600, 300)], gap: 6) == nil, "windows that only happen to touch are not neighbors")
        ok(Seam.find(at: mid, in: [left, win(2, 900, 39, 820, 1012)], gap: 6) == nil, "too far apart")
        let three = Seam.find(at: CGPoint(x: 864, y: 200), in: [left, win(2, 867, 39, 855, 503), win(3, 867, 548, 855, 503)], gap: 6); ok(three?.second.map(\.id) == [2, 3], "two stacked windows move together")
        let flat = Seam.find(at: CGPoint(x: 1200, y: 545), in: [left, win(2, 867, 39, 855, 503), win(3, 867, 548, 855, 503)], gap: 6); ok(flat?.upright == false && flat?.first.map(\.id) == [2] && flat?.second.map(\.id) == [3], "a line that runs sideways")
        if let sm { let l = sm.moved(left.win.frame, isFirst: true, by: 100), r = sm.moved(right.win.frame, isFirst: false, by: 100); ok(l.maxX == 961 && r.minX == 967 && r.maxX == 1722 && l.minX == 6, "the space between stays the same") }
        if let flat { ok(flat.moved(CGRect(x: 0, y: 548, width: 9, height: 503), isFirst: false, by: -40) == CGRect(x: 0, y: 508, width: 9, height: 543), "sideways too") }
        ok(Seam.limit(-900, first: [(855, 300)], second: [(855, 120)]) == -555 && Seam.limit(900, first: [(855, 300)], second: [(855, 120), (855, 400)]) == 455 && Seam.limit(30, first: [(855, 300)], second: [(855, 120)]) == 30, "no window gets smaller than it can")
        ok(Spot.almost.frame(in: a, gap: 0).map { abs($0.midX - a.midX) < 1.5 && abs($0.midY - a.midY) < 1.5 && abs($0.width - a.width * 0.9) < 2 } == true, "almost full is centered")
        // Shortcuts
        var k = Prefs(); func label(_ s: Spot) -> String { HotKeys.combo(s, k)?.label ?? "-" }
        ok(HotKeys.all.allSatisfy { x in HotKeys.combo(x.spot, k).map { HotKeys.twin(x.spot.rawValue, $0, k) == nil } ?? true } && HotKeys.all.count == Spot.allCases.count, "every action has its own keys")
        ok(label(.almost) == "⌃⌥A" && label(.full) == "⌃⌥↩" && label(.nextScreen) == "⌃⌥⌘→" && label(.minimize) == "-", "the keys it comes with")
        k.lead = 0x1000 | 0x100; ok(label(.left) == "⌃⌘←" && label(.nextScreen) == "⌃⇧⌘→", "other keys to start with: \(label(.nextScreen))")
        for m in 0..<16 { let l = Combo.order.enumerated().reduce(0) { $0 | (m >> $1.offset & 1 == 1 ? $1.element.mask : 0) }; guard HotKeys.goodLead(l) else { continue }; k.lead = l; ok(HotKeys.all.allSatisfy { x in HotKeys.combo(x.spot, k).map { HotKeys.twin(x.spot.rawValue, $0, k) == nil } ?? true }, "no doubles starting with \(Combo.signs(l))") }
        ok(!HotKeys.goodLead(0x200) && !HotKeys.goodLead(0x100) && !HotKeys.goodLead(0x1B00), "one key or all four can't start shortcuts")
        k = Prefs(); k.keys["left"] = Combo(code: 0x31, mods: 0x1800); k.keys["right"] = .cleared; k.lead = 0x1000 | 0x100
        ok(label(.left) == "⌃⌥Space" && label(.right) == "-" && label(.top) == "⌃⌘↑", "own keys stay, cleared ones stay cleared"); ok(HotKeys.twin("full", Combo(code: 0x31, mods: 0x1800), k) == "left", "finds who has the keys")
        if let d = try? JSONEncoder().encode(k) { ok(Store.read(d) == k, "own keys are saved") }
        ok(HotKeys.problem(Combo(code: 8, mods: 0), system: []) != nil && HotKeys.problem(Combo(code: 8, mods: 0x200), system: []) != nil && HotKeys.problem(Combo(code: 8, mods: 0x100), system: []) != nil, "keys that would break typing or copying are refused")
        ok(HotKeys.problem(Combo(code: 8, mods: 0x1800), system: []) == nil && HotKeys.problem(Combo(code: 0x60, mods: 0), system: []) == nil && HotKeys.problem(Combo(code: 0x31, mods: 0x800), system: [Combo(code: 0x31, mods: 0x800)]) != nil, "good ones, a function key alone, and one macOS has")
        ok(HeldKey.shift.held(.maskShift) && !HeldKey.option.held(.maskShift), "held keys")
        // Apps left alone
        let me = NSRunningApplication.current, was: Prefs = Store.shared.p
        let listed = AppRef(name: "A", path: "/Applications/A.app", bundleID: "a.b"), bare = AppRef(name: "B", path: "/x/B.app", bundleID: "")
        ok(listed.matches(id: "a.b", path: nil) && listed.matches(id: "zz", path: "/Applications/A.app") && !listed.matches(id: "zz", path: "/other") && !listed.matches(id: nil, path: nil) && bare.matches(id: nil, path: "/x/B.app"), "finds an app on a list")
        ok(!Snapper.skips(me.processIdentifier), "nothing is left alone at first")
        Store.shared.p.snapSkips = [AppRef(name: "me", path: me.bundleURL?.path ?? me.executableURL?.path ?? "", bundleID: me.bundleIdentifier ?? "")]
        if me.bundleURL != nil { ok(Snapper.skips(me.processIdentifier), "an app on the list is left alone") }
        ok((try? JSONEncoder().encode(Store.shared.p)).flatMap { Store.read($0) }?.snapSkips.count == 1, "the list is saved"); Store.shared.p = was
        // Colors
        for h in Accent.choices.map(\.hex) + ["#FFFFFF", "#000000", "#FFE600", "#00FF66", "#FF0000", "#808080", "#FFC0CB", "#0000FF"] {
            let a = Accent(h); ok(a.fill.contrast(.white) >= 4.5 && a.fillDark.contrast(.white) >= 4.5 && a.dark.contrast(Accent.darkCard) >= 5.9 && a.fillDark.contrast(Accent.darkPage) >= 1.5, "\(h) stays readable: \(a.fill.text) \(a.fillDark.text) \(a.dark.text)")
        }
        ok(Accent(Accent.first).fill.text == "#0B5CFF" && Prefs().accent == "#0B5CFF", "Electric is used exactly as picked"); ok(RGB("0b5cff")?.text == "#0B5CFF" && RGB("#12") == nil && RGB("zzzzzz") == nil, "reading a color"); ok(Accent("nonsense") == Accent(Accent.first), "a broken color falls back")

        // Mouse
        ok(Pointer.steps(400, speed: 2) == 200 && Pointer.steps(400, speed: 0.25) == 1600 && Pointer.steps(400, speed: 1000) == 10 && Pointer.steps(1000, speed: 0.25) == 1995, "pointer steps")
        var g = Glide(), sum = 0, n = 0; g.add(120); while g.moving, n < 500 { sum += g.step(0.008); n += 1 }; ok(sum == 120, "a glide covers the whole distance (\(sum))"); ok((20...110).contains(n), "and ends within a second (\(n * 8) ms)")
        g = Glide(); sum = 0; g.add(100); for _ in 0..<5 { _ = g.step(0.008) }; g.add(-50); while g.moving { sum += g.step(0.008) }; ok(sum == -50, "turning back takes over at once (\(sum))")
        ok(Glide.distance(1) == 40 && Glide.distance(-1) == -40 && Glide.distance(0) == 0 && Glide.distance(100) == 300 && Glide.distance(5000) == 900, "wheel distances")

        // Connections
        ok(Links.parse("tcp4 10.0.0.2:51234<->1.2.3.4:443,Established,5120,900,") == .init(proto: "TCP", local: "10.0.0.2:51234", address: "1.2.3.4", port: 443, state: "Established", down: 5120, up: 900), "connection line")
        let v6 = Links.parse("quic6 2001:db8::1%en0.62117<->2001:db8::2%en0.443,,1,2,"); ok(v6?.address == "2001:db8::2" && v6?.port == 443 && v6?.proto == "QUIC", "version 6 line")
        ok(Links.parse("tcp4 127.0.0.1:1<->127.0.0.1:2,Established,1,2,")?.inside == true && Links.parse("tcp6 fe80::1%lo0.1<->fe80::1%lo0.2,,1,2,")?.inside == true && v6?.inside == false, "connections inside this Mac")
        let wait = Links.parse("udp4 *:5353<->*:*,,1,2,"); ok(wait.map(Links.state) == .waiting, "a waiting port"); ok(Links.parse("apsd.371,,286587,1583408,") == nil && Links.parse(",state,bytes_in,bytes_out,") == nil, "program lines are not connections")
        ok(Traffic.parse("tcp6 a%en0.1<->b%en0.443,Weird,1,2,") == nil, "connections are not programs"); ok(Links.read(Data([16, 2, 1, 187, 8, 8, 4, 4])).map { "\($0.0) \($0.1)" } == "8.8.4.4 443", "address from macOS")

        // Online for a while
        let now = Date(timeIntervalSince1970: 1_000_000); var q = Prefs(); q.blocked = [listed, bare]
        ok(q.cut(now: now).count == 2 && q.isCut(listed), "blocked without a pass")
        q.let_(.make("a.b", .minutes, 15, now: now)); ok(q.cut(now: now).map(\.id) == ["/x/B.app"] && !q.isCut(listed), "a pass lets one app through, not the other")
        ok(q.cut(now: now.addingTimeInterval(899)).count == 1 && q.cut(now: now.addingTimeInterval(900)).count == 2 && q.cut(closed: true, now: now).count == 1, "time runs out to the second, also with Deskhand closed")
        q.let_(.make("a.b", .links, 10)); ok(q.passes.count == 1 && q.cut().count == 1 && q.cut(closed: true).count == 2, "a new pass replaces the old one; nobody counts while Deskhand is closed, so then it's blocked")
        q.let_(.make("a.b", .opens, 2)); ok(q.cut(closed: true).count == 2, "the same for opens"); q.block(listed); ok(q.passes.isEmpty && q.blocked.count == 2, "blocking ends the pass and lists the app once"); q.let_(.make("a.b", .opens, 2)); q.free(listed); ok(q.passes.isEmpty && q.blocked.count == 1, "always online ends it too")
        var u = Passes.Use(); u = Passes.step(u, []); ok(u.n == 0, "not opened yet"); u = Passes.step(u, [40]); u = Passes.step(u, [40]); ok(u.n == 1 && u.pid == 40, "one open counts once"); u = Passes.step(u, [40, 41]); ok(u.n == 1, "a second copy is the same open")
        u = Passes.step(u, []); ok(u.n == 1 && u.pid == 0, "quit"); u = Passes.step(u, [50]); ok(u.n == 2 && u.pid == 50, "opened again"); u = Passes.step(u, [51]); ok(u.n == 3, "quit and opened between two looks")
        ok(Pass.make("x", .links, 0).links == 1 && Pass.make("x", .opens, 99_999).opens == 9999, "amounts stay sensible")
        ok(Pass.make("x", .minutes, 15, now: now).text(used: 0, now: now) == "Online for 15 minutes" && Pass.make("x", .minutes, 1, now: now).text(used: 0, now: now.addingTimeInterval(59)) == "Online for 1 second" && Pass.make("x", .minutes, 600, now: now).text(used: 0, now: now) == "Online for 10 hours", "time left in words")
        ok(Pass.make("x", .links, 10).text(used: 9) == "1 connection left" && Pass.make("x", .links, 10).text(used: 10) == "No connections left" && Pass.make("x", .opens, 3).text(used: 1) == "2 opens left" && Pass.make("x", .opens, 1).text(used: 1) == "Until it quits", "counts left in words")
        // Saving and restoring
        var s = Prefs(); s.gap = 14; s.accent = "#FF7A00"; s.blocked = [listed]; s.quitNever = [bare]; s.keys = ["left": Combo(code: 0x31, mods: 0x1800)]; s.welcomed = true; s.importsOffered = true; s.barButtons.append(BarButton(id: "mine", kind: .url, name: "YouTube", symbol: "star", value: "https://x.y/{text}", custom: true)); s.passes = [.make("a.b", .links, 5)]
        if let d = try? Backup.write(s, login: true, version: "1") { let r = try? Backup.read(d); s.passes = []; ok(r?.settings == s && r?.login == true, "saved settings come back the same, without passes"); ok(!String(decoding: d, as: UTF8.self).contains(NSUserName()), "nothing about the person in the file") } else { ok(false, "settings are written") }
        func why(_ t: String) -> String { do { _ = try Backup.read(Data(t.utf8)); return "fine" } catch { return error.localizedDescription } }
        ok(why("hello").contains("doesn't hold") && why("{}").contains("doesn't hold") && why(#"{"app":"Deskhand","system":"Windows","settings":{}}"#).contains("Windows") && why(#"{"app":"Deskhand","settings":{"gap":"x"}}"#).contains("damaged") && why(#"{"app":"Deskhand"}"#).contains("damaged"), "other files are turned down")
        if let r = try? Backup.read(Data(#"{"app":"Deskhand","settings":{"gap":900,"pointerSpeed":0,"lead":0,"accent":"blue","barButtons":[]}}"#.utf8)) { ok(r.settings.gap == 24 && r.settings.pointerSpeed == 0.25 && r.settings.lead == HotKeys.firstLead && r.settings.accent == Accent.first && r.settings.barButtons.count == BarButton.builtIn.count && r.settings.welcomed, "nonsense in a file is put right") } else { ok(false, "nonsense in a file is put right") }
        // The line between windows, and whether the cursor matters at all
        let pair = [win(1, 6, 39, 855, 1012), win(2, 867, 39, 855, 1012)]
        ok(Seam.any(in: pair, gap: 6) && !Seam.any(in: [win(1, 6, 39, 855, 1012), win(2, 1000, 39, 700, 1012)], gap: 6) && !Seam.any(in: [win(1, 6, 39, 855, 1012)], gap: 6) && !Seam.any(in: [], gap: 6), "knows whether windows are side by side")
        ok(!Seam.any(in: [win(9, 0, 30, 1728, 1030)] + pair, gap: 6) && Seam.any(in: [win(9, 700, 30, 400, 500)] + pair, gap: 6), "a line under another window only counts where it can be seen"); ok(Seam.any(in: [win(2, 867, 39, 855, 503), win(3, 867, 548, 855, 503)], gap: 6), "one above the other counts too")

        tools(); newcomers(); comfort()
        let old = Store.read(Data(#"{"gap":12,"netOn":false}"#.utf8))
        ok(old?.gap == 12 && old?.netOn == false && old?.barOn == true, "old settings keep working")
        print(failed == 0 ? "All \(count) checks passed" : "\(failed) of \(count) failed"); exit(failed == 0 ? 0 : 1)
    }
}
