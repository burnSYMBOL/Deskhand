import AppKit
/// Fast checks of everything that can be checked without touching the screen.
enum Checks {
    static var failed = 0, count = 0
    static func ok(_ c: Bool, _ what: String) { count += 1; if !c { failed += 1; print("FAILED: \(what)") } }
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

        func sel(_ t: String, edit: Bool = false) -> Selection { Selection(text: t, frame: .zero, editable: edit, element: nil) }
        ok(sel("https://example.com/a?b=1").link != nil && sel("example.com").link != nil, "links found"); ok(sel("hello there").link == nil && sel("hello").link == nil, "plain text is no link")
        ok(TextBar.buttons(for: sel("hi"), canPaste: true).map(\.id) == ["copy", "search", "translate"], "read-only text: no cut or paste")
        ok(TextBar.buttons(for: sel("hi", edit: true), canPaste: false).map(\.id) == ["cut", "copy", "search", "translate"], "empty clipboard: no paste")
        ok(TextBar.buttons(for: sel("hi", edit: true), canPaste: true).map(\.id).prefix(3) == ["cut", "copy", "paste"], "editable: all three")
        ok(TextBar.address("https://x.com/?q={text}", "a&b c#é")?.absoluteString == "https://x.com/?q=a%26b%20c%23%C3%A9", "text is escaped"); ok(TextBar.address("example.com/{text}", "a")?.scheme == "https", "https added")
        ok(TextBar.recase("hello world", .title) == "Hello World", "title case")

        var p = Prefs(); p.quitNever = [AppRef(name: "Unity Hub", path: "/Applications/Unity Hub.app", bundleID: "com.unity3d.unityhub")]
        ok(!QuitOnClose.shouldQuit("com.unity3d.unityhub", path: "", p), "Unity Hub is kept"); ok(QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "others quit"); ok(!QuitOnClose.shouldQuit("com.apple.finder", path: "", p), "Finder is kept")
        p.quitOnlyListed = true; ok(!QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "only listed"); p.quitOnly = [AppRef(name: "T", path: "/x", bundleID: "com.apple.TextEdit")]; ok(QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "listed quits")
        p.quitOn = false; ok(!QuitOnClose.shouldQuit("com.apple.TextEdit", path: "", p), "off is off")

        ok(Firewall.matches("/Applications/A.app/Contents/MacOS/A", "/Applications/A.app") && !Firewall.matches("/Applications/A.app2/x", "/Applications/A.app"), "path match"); ok(!Firewall.matches("", "/Applications/A.app"), "unknown path is not blocked")
        ok(Firewall.isLoopback(Data([16, 2, 0, 80, 127, 0, 0, 1])) && !Firewall.isLoopback(Data([16, 2, 0, 80, 8, 8, 8, 8])), "loopback")
        ok(Traffic.parse("Google Chrome H.812,5120,900,")?.pid == 812 && Traffic.parse("time,,bytes_in,bytes_out,") == nil, "nettop line")

        let t = MissionControl.Thumb(title: "Doc", frame: CGRect(x: 0, y: 0, width: 300, height: 200), index: 0)
        ok(MissionControl.match(t, [("Doc", CGRect(x: 0, y: 0, width: 900, height: 600), "A"), ("Other", CGRect(x: 0, y: 0, width: 900, height: 600), "B")]) == [0], "thumb by title")
        ok(MissionControl.match(t, [("Doc", CGRect(x: 0, y: 0, width: 600, height: 600), "A"), ("Doc", CGRect(x: 0, y: 0, width: 900, height: 600), "A")]) == [1], "thumb by shape")
        ok(MissionControl.match(t, [("Doc", CGRect(x: 0, y: 0, width: 900, height: 600), "A"), ("Doc", CGRect(x: 9, y: 0, width: 900, height: 600), "A")]).count == 2, "twins are not guessed")
        ok(MissionControl.match(t, [("Other", CGRect(x: 0, y: 0, width: 900, height: 600), "A")]).isEmpty, "stranger is left alone")

        let old = Store.read(Data(#"{"gap":12,"netOn":false}"#.utf8))
        ok(old?.gap == 12 && old?.netOn == false && old?.barOn == true, "old settings keep working")
        print(failed == 0 ? "All \(count) checks passed" : "\(failed) of \(count) failed"); exit(failed == 0 ? 0 : 1)
    }
}
