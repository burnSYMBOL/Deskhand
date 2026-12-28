import AppKit
import CPriv

/// The one place that sees mouse and scroll events before other apps do. Runs on its own thread.
/// It handles: swiping on title bars, dragging windows to edges, dragging the line between windows, the mouse wheel, and clicks in Mission Control.
final class Taps {
    static let shared = Taps()
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private(set) var running = false

    func start() {
        guard !running, AX.trusted else { return }
        let types: [CGEventType] = [.scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                        callback: { _, type, event, _ in Taps.shared.handle(type, event) }, userInfo: nil) else { return }
        tap = t; running = true
        // Movement comes in through a second one that is off unless something on the screen reacts to the cursor. While it is off macOS doesn't wake Deskhand at all.
        moves = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventType.mouseMoved.rawValue,
                                  callback: { _, type, event, _ in Taps.shared.handle(type, event, moves: true) }, userInfo: nil)
        let m = moves
        if let m { CGEvent.tapEnable(tap: m, enable: false) }
        let th = Thread { [weak self] in
            let src = CFMachPortCreateRunLoopSource(nil, t, 0)
            self?.loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            if let m { CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, m, 0), .commonModes) }
            CGEvent.tapEnable(tap: t, enable: true)
            CFRunLoopRun()
        }
        th.name = "input"; th.qualityOfService = .userInteractive
        th.start()
        lock.lock(); let on = !reasons.isEmpty; lock.unlock()
        if on, let m { CGEvent.tapEnable(tap: m, enable: true) }
    }

    /// Who needs to know where the cursor is. Nobody, most of the time.
    enum Reason { case neighbors, mission }
    private var moves: CFMachPort?, reasons = Set<Reason>()
    private let lock = NSLock()
    private(set) var heard = 0 // movements that came in, for the checks
    var following: Bool { lock.lock(); defer { lock.unlock() }; return !reasons.isEmpty }
    func follow(_ why: Reason, _ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        let was = !reasons.isEmpty
        if on { reasons.insert(why) } else { reasons.remove(why) }
        if was != !reasons.isEmpty, let moves { CGEvent.tapEnable(tap: moves, enable: !was) }
    }

    func handle(_ type: CGEventType, _ e: CGEvent, moves m: Bool = false) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if m { lock.lock(); if !reasons.isEmpty, let moves { CGEvent.tapEnable(tap: moves, enable: true) }; lock.unlock(); return pass }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            DispatchQueue.main.async { Live.shared.refresh() } // perhaps the permission was taken away
            return pass
        case .scrollWheel:
            if Smooth.isOurs(e) { return pass }
            return Swipes.shared.scroll(e) || Wheel.shared.scroll(e) || Smooth.shared.scroll(e) ? nil : pass
        case .mouseMoved:
            heard &+= 1; MissionControl.shared.moved(e.location); SeamDrag.shared.moved(e.location)
        case .leftMouseDown:
            SeamDrag.shared.changed()
            if MissionControl.shared.down(e.location, alt: Store.shared.now.mcKey.held(e.flags)) { return nil }
            Smooth.shared.stop()
            if SeamDrag.shared.down(e.location, alone: Store.shared.now.seamKey.held(e.flags)) { return nil }
            EdgeDrag.shared.down(e.location)
        case .leftMouseDragged:
            if SeamDrag.shared.dragged(e.location) { return nil }
            EdgeDrag.shared.dragged(e.location)
        case .leftMouseUp:
            SeamDrag.shared.changed()
            if MissionControl.shared.up() || SeamDrag.shared.up() { return nil }
            EdgeDrag.shared.up(e.location)
        default: break
        }
        return pass
    }
}

/// Makes a mouse wheel turn the usual way while the trackpad keeps its natural direction.
final class Wheel {
    static let shared = Wheel()
    private var devices: [UInt64: Bool] = [:]
    private var checked = 0.0
    private var naturalNow = true

    /// The Mac's "natural scrolling" switch. Reversed wheels only happen while it is on.
    static var natural: Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return CFPreferencesCopyAppValue("com.apple.swipescrolldirection" as CFString, kCFPreferencesAnyApplication) as? Bool ?? true
    }

    /// Always false: the event goes on, just turned around.
    func scroll(_ e: CGEvent) -> Bool {
        let p = Store.shared.now
        guard p.mouseOn else { return false }
        let t = ProcessInfo.processInfo.systemUptime
        if t - checked > 3 { checked = t; naturalNow = Self.natural }
        guard naturalNow else { return false }
        // Fingers on glass always report a phase; wheels never do.
        let touch = e.getIntegerValueField(.scrollWheelEventScrollPhase) != 0 || e.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        if touch { guard p.magicMouse, fromMagicMouse(e) else { return false } }
        Self.turn(e)
        return false
    }

    static func turn(_ e: CGEvent) {
        let whole = e.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let point = e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let fixed = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        // The whole-line value must be written first: macOS recalculates the other two from it.
        e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -whole)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixed)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -point)
    }

    private func fromMagicMouse(_ e: CGEvent) -> Bool {
        let id = dh_event_sender(e)
        guard id != 0 else { return false }
        if let known = devices[id] { return known }
        var yes = false
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
        if service != 0 {
            func up(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            }
            let product = up("ProductID") as? Int ?? 0
            yes = [0x030d, 0x0269, 0x0323].contains(product) || (up("Product") as? String ?? "").localizedCaseInsensitiveContains("Magic Mouse")
            IOObjectRelease(service)
        }
        if devices.count > 64 { devices.removeAll() }
        devices[id] = yes
        return yes
    }
}

/// Two fingers on a title bar: up fills the screen, sideways snaps, down puts back.
final class Swipes {
    static let shared = Swipes()
    private var window: AX?
    private var screen: NSScreen?
    private var x: CGFloat = 0, y: CGFloat = 0
    private var active = false, eatMomentum = false, at = CGPoint.zero
    private(set) var begun = 0

    /// True when the event was part of a title bar swipe and must not reach the app.
    func scroll(_ e: CGEvent) -> Bool {
        let phase = NSEvent.Phase(rawValue: UInt(e.getIntegerValueField(.scrollWheelEventScrollPhase)))
        let momentum = e.getIntegerValueField(.scrollWheelEventMomentumPhase)
        if momentum != 0 { return eatMomentum }
        guard let ev = NSEvent(cgEvent: e) else { return false }
        if ev.phase.contains(.began) {
            begun += 1
            active = false; eatMomentum = false
            let p = Store.shared.now
            guard p.snapOn, p.swipeOn, !MissionControl.shared.showing, let w = Self.titleBar(at: e.location) else { return false }
            window = w; screen = NSScreen.containing(e.location); at = e.location
            x = 0; y = 0; active = true; eatMomentum = true
        }
        guard active else { return false }
        _ = phase
        // Natural scrolling reports content movement, so turn it back into finger movement.
        let flip: CGFloat = ev.isDirectionInvertedFromDevice ? 1 : -1
        x += ev.scrollingDeltaX * flip
        y -= ev.scrollingDeltaY * flip
        let spot = Spot.swipe(right: x, up: y, downMinimizes: Store.shared.now.downMinimizes)
        if ev.phase.contains(.ended) {
            active = false
            DispatchQueue.main.async { Ghost.shared.hide() }
            if let spot, let w = window { Snapper.shared.act(spot, on: w) }
            window = nil
        } else if ev.phase.contains(.cancelled) {
            active = false; window = nil
            DispatchQueue.main.async { Ghost.shared.hide() }
        } else {
            let s = screen, c = at
            DispatchQueue.main.async { Ghost.shared.show(spot, screen: s, at: c) }
        }
        return true
    }

    /// The window whose title bar is under the point.
    static func titleBar(at p: CGPoint) -> AX? {
        guard let w = ScreenWindow.at(p), p.y - w.frame.minY < 60, !Snapper.skips(w.pid), let ax = w.ax, !ax.isFullScreen else { return nil }
        var bar: CGFloat = 28
        // The close button sits in the middle of the bar, so twice its distance from the top is the bar's height.
        if let c = ax.closeButton?.frame { bar = min(58, max(28, (c.midY - w.frame.minY) * 2)) }
        else if ax.subrole != "AXStandardWindow" { return nil }
        return p.y - w.frame.minY <= bar ? ax : nil
    }
}

/// Dragging a window against an edge of the screen.
final class EdgeDrag {
    static let shared = EdgeDrag()
    private var start = CGPoint.zero, grabbed: ScreenWindow?, moving = false, spot: Spot?, screen: NSScreen?
    private var looked = 0.0, appleOn = false, appleChecked = -100.0, tries = 0

    func down(_ p: CGPoint) {
        grabbed = nil; moving = false; spot = nil; tries = 0; start = p
        let s = Store.shared.now
        guard s.snapOn, s.dragOn else { return }
        let t = ProcessInfo.processInfo.systemUptime
        if t - appleChecked > 5 { appleChecked = t; appleOn = AppleTiling.on }
        guard !appleOn else { return }
        grabbed = ScreenWindow.at(p).flatMap { Snapper.skips($0.pid) ? nil : $0 }
    }
    func recheck() { appleChecked = -100 }

    func dragged(_ p: CGPoint) {
        guard let g = grabbed else { return }
        let t = ProcessInfo.processInfo.systemUptime
        if !moving {
            guard hypot(p.x - start.x, p.y - start.y) > 8, t - looked > 0.04 else { return }
            looked = t; tries += 1
            // It is a window drag only if the window itself follows the cursor without changing size.
            guard let now = ScreenWindow.one(g.id), tries < 40 else { grabbed = nil; return }
            if now.frame.size != g.frame.size { grabbed = nil; return }
            moving = now.frame.origin != g.frame.origin
            if !moving { return }
        }
        let s = NSScreen.containing(p)
        let next = s.flatMap { Spot.edge(p, screen: $0.topLeftFrame) }
        guard next != spot else { return }
        spot = next; screen = s
        DispatchQueue.main.async { Ghost.shared.show(next, screen: s, at: p) }
    }

    func up(_ p: CGPoint) {
        defer { grabbed = nil; moving = false; spot = nil }
        guard let g = grabbed, let spot else { return }
        DispatchQueue.main.async { Ghost.shared.hide() }
        // Let the app finish its own drag first, or it puts the window back under the cursor.
        Snapper.shared.queue.asyncAfter(deadline: .now() + 0.06) {
            guard let ax = ScreenWindow.one(g.id)?.ax else { return }
            Snapper.shared.act(spot, on: ax)
        }
    }
}
