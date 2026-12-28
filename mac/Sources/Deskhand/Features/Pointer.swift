import AppKit
import IOKit
import IOKit.hidsystem

/// How fast the pointer moves with a mouse. Trackpads are left alone.
final class Pointer {
    static let shared = Pointer()
    private let queue = DispatchQueue(label: "pointer", qos: .utility)
    private var client: IOHIDEventSystemClient?
    private var set: [UInt64: Double] = [:] // what each connected mouse was last told
    /// Names of the mice that are connected. Read on the main thread.
    private(set) var mice: [String] = []

    // macOS counts how many steps of the mouse make a distance: fewer steps, faster pointer. 400 when a mouse doesn't say.
    static func steps(_ usual: Double, speed: Double) -> Double { min(max(usual / speed, 10), 1995) }
    static func label(_ v: Double) -> String { v == 1 ? "As macOS sets it" : String(format: v < 1 ? "%.2f×" : "%.1f×", v) }

    /// The public way to make this connection may only look; this one may also change things.
    private static func connect() -> IOHIDEventSystemClient? {
        typealias Make = @convention(c) (CFAllocator?) -> Unmanaged<IOHIDEventSystemClient>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOHIDEventSystemClientCreate") else { return nil }
        return unsafeBitCast(f, to: Make.self)(nil)?.takeRetainedValue()
    }
    private func services() -> [IOHIDServiceClient] {
        if client == nil { client = Self.connect() }
        guard let client else { return [] }
        return (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []).filter(Self.isMouse)
    }
    private static func isMouse(_ s: IOHIDServiceClient) -> Bool {
        // A trackpad also says it can point, so rule out anything that reports fingers.
        guard IOHIDServiceClientConformsTo(s, 1, 2) != 0, IOHIDServiceClientConformsTo(s, 13, 5) == 0, IOHIDServiceClientConformsTo(s, 13, 12) == 0 else { return false }
        return !name(s).localizedCaseInsensitiveContains("trackpad") && IOHIDServiceClientCopyProperty(s, "HIDPointerAccelerationType" as CFString) as? String != "HIDTrackpadAcceleration"
    }
    private static func name(_ s: IOHIDServiceClient) -> String { IOHIDServiceClientCopyProperty(s, "Product" as CFString) as? String ?? "Mouse" }
    private static func number(_ s: IOHIDServiceClient, _ k: String) -> Double? { (IOHIDServiceClientCopyProperty(s, k as CFString) as? NSNumber).map { $0.doubleValue / 65536 } }
    private static func write(_ s: IOHIDServiceClient, _ k: String, _ v: Double) { IOHIDServiceClientSetProperty(s, k as CFString, NSNumber(value: Int32(v * 65536))) }

    /// What each mouse came with, kept on disk so a crash can't make a changed value look like the original. Only good until the Mac restarts.
    private static var usual: [String: Double] {
        get { Store.defaults.dictionary(forKey: "mouseSteps") as? [String: Double] ?? [:] }
        set { Store.defaults.set(newValue, forKey: "mouseSteps") }
    }
    private static let boot: String = { var t = timeval(), n = MemoryLayout<timeval>.size; sysctlbyname("kern.boottime", &t, &n, nil, 0); return "\(t.tv_sec)" }()

    func update() { queue.async { self.set = [:]; self.apply() } }
    /// A mouse came or went, or the Mac woke up.
    func check() { queue.async { self.apply() } }
    private var port: IONotificationPortRef?
    /// Has macOS say when a mouse is plugged in, connected or taken away.
    func listen() {
        guard port == nil, let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
        port = p; IONotificationPortSetDispatchQueue(p, queue)
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var i: io_iterator_t = 0
            IOServiceAddMatchingNotification(p, kind, IOServiceMatching("IOHIDDevice"), { _, i in
                Pointer.drain(i)
                // It takes a moment before a new mouse can be told anything.
                for t in [0.3, 1.5, 4] { Pointer.shared.queue.asyncAfter(deadline: .now() + t) { Pointer.shared.apply() } }
            }, nil, &i)
            Self.drain(i) // the ones already there; the next one is only announced after this
        }
    }
    private static func drain(_ i: io_iterator_t) { while case let s = IOIteratorNext(i), s != 0 { IOObjectRelease(s) } }

    private func apply() {
        let p = Store.shared.now, speed = p.mouseOn ? p.pointerSpeed : 1, all = services()
        for s in all {
            guard let id = (IOHIDServiceClientGetRegistryID(s) as? NSNumber)?.uint64Value else { continue }
            let key = "\(Self.boot)-\(id)"
            if speed == 1 { // back to normal, but only if Deskhand changed it
                if let u = Self.usual[key] { Self.put(s, u); Self.usual[key] = nil }
                set[id] = nil; continue
            }
            let now = Self.number(s, "HIDPointerResolution") ?? 400, usual = Self.usual[key] ?? now, want = Self.steps(usual, speed: speed)
            if set[id] == want, abs(now - want) < 0.5 { continue }
            if Self.usual[key] == nil { Self.usual = Self.usual.filter { $0.key.hasPrefix(Self.boot) }.merging([key: usual]) { a, _ in a } }
            Self.put(s, want); set[id] = want
        }
        let names = all.map(Self.name)
        DispatchQueue.main.async { if names != self.mice { self.mice = names; Live.shared.objectWillChange.send() } }
    }
    private static func put(_ s: IOHIDServiceClient, _ steps: Double) {
        write(s, "HIDPointerResolution", steps)
        // The new value only counts once the acceleration is written again, so write what is already there.
        let k = IOHIDServiceClientCopyProperty(s, "HIDPointerAccelerationType" as CFString) as? String ?? "HIDMouseAcceleration"
        write(s, k, number(s, k) ?? CFPreferencesCopyAppValue("com.apple.mouse.scaling" as CFString, kCFPreferencesAnyApplication) as? Double ?? 0.6875)
    }
    /// Leaves every mouse as it was.
    func restore() {
        queue.sync {
            guard !Self.usual.isEmpty else { return }
            for s in services() { if let id = IOHIDServiceClientGetRegistryID(s) as? NSNumber, let u = Self.usual["\(Self.boot)-\(id.uint64Value)"] { Self.put(s, u) } }
            Self.usual = [:]
        }
    }
}

/// How far is left to scroll, and how much of it to do now. Starts at once and slows down gently.
struct Glide {
    private(set) var left = 0.0
    private var owed = 0.0
    /// One click of the wheel. Slow turns still move a readable distance; fast spins go further, as macOS does.
    static func distance(_ points: Double) -> Double { points == 0 ? 0 : (points < 0 ? -1 : 1) * min(max(abs(points) * 3, 40), 900) }
    mutating func add(_ d: Double) { if d * left < 0 { left = 0; owed = 0 }; left += d } // turning back stops the old direction at once
    mutating func step(_ dt: Double) -> Int {
        let part = abs(left) < 1 ? left : left * (1 - exp(-dt / 0.085))
        left -= part; owed += part
        if abs(left) < 0.01 { left = 0 }
        let whole = left == 0 ? owed.rounded() : owed.rounded(.towardZero)
        owed = left == 0 ? 0 : owed - whole
        return Int(whole)
    }
    var moving: Bool { left != 0 }
}

/// Turns the steps of a mouse wheel into one smooth movement.
final class Smooth {
    static let shared = Smooth()
    private static let mark: Int64 = 0x4448_534D
    private let queue = DispatchQueue(label: "smooth", qos: .userInteractive)
    private var y = Glide(), x = Glide(), timer: DispatchSourceTimer?, last = 0.0, at = CGPoint.zero
    private let source: CGEventSource? = { let s = CGEventSource(stateID: .hidSystemState); s?.userData = Smooth.mark; return s }()

    static func isOurs(_ e: CGEvent) -> Bool { e.getIntegerValueField(.eventSourceUserData) == mark }

    /// True when the step was taken over and must not reach the app.
    func scroll(_ e: CGEvent) -> Bool {
        let p = Store.shared.now
        guard p.mouseOn, p.smoothOn, source != nil, e.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return false }
        // With a key held, a step means something else: zooming, or scrolling sideways.
        guard e.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]) else { return false }
        let dy = Glide.distance(Double(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))), dx = Glide.distance(Double(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)))
        guard dy != 0 || dx != 0 else { return false }
        let c = e.location
        queue.async { [self] in
            y.add(dy); x.add(dx); at = c
            guard timer == nil else { return }
            last = ProcessInfo.processInfo.systemUptime - 0.008
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .microseconds(500))
            t.setEventHandler { [weak self] in self?.tick() }
            timer = t; t.resume()
        }
        return true
    }
    func stop() { queue.async { self.end() } }
    private func end() { timer?.cancel(); timer = nil; x = Glide(); y = Glide() }

    private func tick() {
        // What is left belongs to the window it was meant for: stop when the cursor has gone somewhere else.
        if let c = CGEvent(source: nil)?.location, hypot(c.x - at.x, c.y - at.y) > 60 { end(); return }
        let t = ProcessInfo.processInfo.systemUptime, dt = min(0.05, t - last); last = t
        let dy = y.step(dt), dx = x.step(dt)
        if dy != 0 || dx != 0, let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) {
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); e.flags = []
            e.post(tap: .cgSessionEventTap)
        }
        if !x.moving, !y.moving { end() }
    }
}
