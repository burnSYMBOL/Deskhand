import AppKit
import CoreAudio
import CPriv

/// An app that plays at its own volume, 0 to 1.
struct AppVolume: Codable, Hashable, Identifiable { var app: AppRef, level: Double; var id: String { app.id } }

/// Small helpers around Core Audio's properties.
enum Audio {
    typealias ID = AudioObjectID
    static let system = ID(kAudioObjectSystemObject), queue = DispatchQueue(label: "sound")
    static func at(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ e: UInt32 = 0) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: scope, mElement: e) }
    static func get<T>(_ o: ID, _ a: AudioObjectPropertyAddress, _ zero: T) -> T? { var a = a, v = zero, n = UInt32(MemoryLayout<T>.size); return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : nil }
    static func set<T>(_ o: ID, _ a: AudioObjectPropertyAddress, _ v: T) -> Bool { var a = a, v = v; return AudioObjectSetPropertyData(o, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr }
    static func list(_ o: ID, _ a: AudioObjectPropertyAddress) -> [ID] {
        var a = a, n: UInt32 = 0; guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var l = [ID](repeating: 0, count: Int(n) / MemoryLayout<ID>.size); guard AudioObjectGetPropertyData(o, &a, 0, nil, &n, &l) == noErr else { return [] }; return Array(l.prefix(Int(n) / MemoryLayout<ID>.size))
    }
    static func text(_ o: ID, _ s: AudioObjectPropertySelector) -> String { var a = at(s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size); return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v?.takeRetainedValue() as String? ?? "" : "" }
    /// Hears when a property changes, until told to stop.
    final class Ear {
        private let o: ID, act: AudioObjectPropertyListenerBlock; private var a: AudioObjectPropertyAddress
        init(_ o: ID, _ a: AudioObjectPropertyAddress, _ f: @escaping () -> Void) { self.o = o; self.a = a; act = { _, _ in f() }; AudioObjectAddPropertyListenerBlock(o, &self.a, Audio.queue, act) }
        deinit { AudioObjectRemovePropertyListenerBlock(o, &a, Audio.queue, act) }
    }

    // Outputs
    static func outputs() -> [ID] { list(system, at(kAudioHardwarePropertyDevices)).filter { !list($0, at(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)).isEmpty && get($0, at(kAudioDevicePropertyIsHidden), UInt32(0)) != 1 && text($0, kAudioObjectPropertyName) != "Deskhand volume" } }
    static var output: ID { Audio.get(system, at(kAudioHardwarePropertyDefaultOutputDevice), ID(0)) ?? 0 }
    static func choose(_ d: ID) { _ = set(system, at(kAudioHardwarePropertyDefaultOutputDevice), d) }
    static let volumeAt = at(0x766D_7663 /* vmvc: the volume the keys change */, kAudioObjectPropertyScopeOutput), muteAt = at(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
    static func volume(_ d: ID) -> Float? { get(d, volumeAt, Float32(0)) }

    // Programs that use sound
    static func processes() -> [ID] { list(system, at(kAudioHardwarePropertyProcessObjectList)) }
    static func pid(_ p: ID) -> pid_t { get(p, at(kAudioProcessPropertyPID), pid_t(0)) ?? 0 }
    static func plays(_ p: ID) -> Bool { get(p, at(kAudioProcessPropertyIsRunningOutput), UInt32(0)) == 1 }
    static func hears(_ p: ID) -> Bool { get(p, at(kAudioProcessPropertyIsRunningInput), UInt32(0)) == 1 }
    /// The app a process belongs to. Nil for parts of macOS.
    static func app(_ p: ID) -> AppRef? { let n = pid(p); guard n > 0, n != getpid() else { return nil }; let o = Owner.of(n, name: text(p, kAudioProcessPropertyBundleID)); return o.app.path.isEmpty || Newcomer.isApple(o.app.path) && !o.app.path.hasPrefix("/System/Applications") && !o.app.path.hasPrefix("/System/Volumes/Preboot/Cryptexes/App") ? nil : o.app }
}

/// Apps that are quieter than the rest. While such an app plays, Deskhand passes its sound on at the chosen volume; while it is silent, nothing runs.
final class Volumes {
    static let shared = Volumes()
    private struct Tap { let ref: UnsafeMutableRawPointer, parts: [AudioObjectID], output: AudioObjectID }
    private var taps: [String: Tap] = [:], ears: [Audio.Ear] = [], parts: [AudioObjectID: (ear: Audio.Ear, app: AppRef)] = [:], other = Set<AudioObjectID>() // all on Audio.queue
    static let service = "kTCCServiceAudioCapture"
    enum Right { case yes, no, unasked }
    static var right: Right { switch dh_tcc(service) { case 0: .yes; case 1: .no; default: .unasked } }
    static var possible: Bool { if #available(macOS 14.2, *) { true } else { false } }
    private var asking = false

    /// From any thread. After a change of the settings.
    func update() {
        let l = Store.shared.now.volumes.filter { $0.level < 0.995 }
        guard !l.isEmpty, Self.possible else { Audio.queue.async { self.drop() }; return }
        switch Self.right {
        case .yes: Audio.queue.async { self.listen(); self.look() }
        case .no: Audio.queue.async { self.drop() }; DispatchQueue.main.async { Side.shared.tell() }
        case .unasked: DispatchQueue.main.async { [self] in guard !asking else { return }; asking = true; dh_tcc_ask(Self.service) { _ in DispatchQueue.main.async { self.asking = false; Side.shared.tell(); if Self.right == .yes { self.update() } } } }
        }
    }
    func stop() { Audio.queue.sync { drop() } }
    private func drop() { taps.values.forEach { dh_tap_stop($0.ref) }; taps = [:]; ears = []; parts = [:]; other = [] }
    private func listen() {
        guard ears.isEmpty else { return }
        ears = [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice].map { Audio.Ear(Audio.system, Audio.at($0)) { [weak self] in self?.look() } }
    }
    /// A program started or ended, began or stopped playing, or the output changed.
    private func look() {
        guard !ears.isEmpty else { return }
        let want = Dictionary(Store.shared.now.volumes.filter { $0.level < 0.995 }.map { ($0.id, $0.level) }) { a, _ in a }, here = Audio.processes(), out = Audio.output, uid = Audio.text(out, kAudioDevicePropertyDeviceUID)
        for p in parts.keys where !here.contains(p) || want[parts[p]!.app.id] == nil { parts[p] = nil }; other.formIntersection(here)
        if want != last { other = []; last = want }
        for p in here where parts[p] == nil && !other.contains(p) { if let a = Audio.app(p), want[a.id] != nil { parts[p] = (Audio.Ear(p, Audio.at(kAudioProcessPropertyIsRunningOutput)) { [weak self] in self?.look() }, a) } else { other.insert(p) } }
        for (id, level) in want {
            let mine = parts.filter { $0.value.app.id == id }.map(\.key).sorted(), loud = mine.contains(where: Audio.plays), had = taps[id]
            if let had, loud, had.parts == mine, had.output == out { dh_tap_gain(had.ref, Self.gain(level)); continue }
            if let had { dh_tap_stop(had.ref); taps[id] = nil }
            if loud, out != 0, let r = dh_tap_start(mine, Int32(mine.count), uid, Self.gain(level)) { taps[id] = Tap(ref: r, parts: mine, output: out) }
        }
        for id in taps.keys where want[id] == nil { dh_tap_stop(taps[id]!.ref); taps[id] = nil }
    }
    private var last: [String: Double] = [:]
    /// Ears don't hear evenly: half on the slider should sound like half.
    static func gain(_ level: Double) -> Float { let l = min(1, max(0, level)); return Float(l * l) }
    var running: Int { Audio.queue.sync { taps.count } }

    /// Apps that make sound now, and those with a volume of their own.
    static func apps() -> [AppRef] {
        var l = Store.shared.now.volumes.map(\.app); for p in Audio.processes() where Audio.plays(p) { if let a = Audio.app(p), !l.contains(where: { $0.id == a.id }) { l.append(a) } }
        return l.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    static func level(_ id: String, _ p: Prefs) -> Double { p.volumes.first { $0.id == id }?.level ?? 1 }
    static func set(_ a: AppRef, _ level: Double) { var l = Store.shared.p.volumes; l.removeAll { $0.id == a.id }; if level < 0.995 { l.append(AppVolume(app: a, level: max(0, level))) }; if l != Store.shared.p.volumes { Store.shared.p.volumes = l } }
}

/// Every output keeps the volume it had: headphones theirs, the speakers theirs.
final class Outputs {
    static let shared = Outputs()
    struct Kept: Codable, Equatable { var volume: Float, muted: Bool }
    private var ears: [Audio.Ear] = [], own: [Audio.Ear] = [], now: AudioObjectID = 0, settle = Date.distantPast // on Audio.queue
    static let key = "outputVolumes"
    static var kept: [String: Kept] { get { Store.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:] } set { Store.defaults.set(try? JSONEncoder().encode(newValue), forKey: key) } }
    func update() { let on = Store.shared.now.soundOn; Audio.queue.async { [self] in if on, ears.isEmpty { ears = [Audio.Ear(Audio.system, Audio.at(kAudioHardwarePropertyDefaultOutputDevice)) { [weak self] in self?.changed() }]; now = 0; changed(first: true) } else if !on { ears = []; own = []; now = 0 } } }
    /// Another output. It gets its volume back; the first time it just keeps what it has.
    private func changed(first: Bool = false) {
        let d = Audio.output; guard d != 0, d != now else { return }; now = d; let uid = Audio.text(d, kAudioDevicePropertyDeviceUID)
        if !first, let k = Self.kept[uid] {
            settle = Date().addingTimeInterval(1.5); put(d, k) // Bluetooth headphones set a volume of their own right after they connect, so it is done twice
            Audio.queue.asyncAfter(deadline: .now() + 1.4) { [weak self] in if self?.now == d { self?.put(d, k) } }
        } else { keep() }
        own = [Audio.volumeAt, Audio.muteAt].map { a in Audio.Ear(d, a) { [weak self] in self?.keep() } }
    }
    private func put(_ d: AudioObjectID, _ k: Kept) { if let v = Audio.volume(d), abs(v - k.volume) > 0.005 { _ = Audio.set(d, Audio.volumeAt, k.volume) }; if let m = Audio.get(d, Audio.muteAt, UInt32(0)), (m == 1) != k.muted { _ = Audio.set(d, Audio.muteAt, UInt32(k.muted ? 1 : 0)) } }
    private var due = false
    /// The user changed the volume. Written once it stands still.
    private func keep() {
        guard !due else { return }; due = true
        Audio.queue.asyncAfter(deadline: .now() + 1) { [self] in due = false; guard now != 0, !ears.isEmpty, Date() > settle, let v = Audio.volume(now) else { return }; let k = Kept(volume: v, muted: Audio.get(now, Audio.muteAt, UInt32(0)) == 1), uid = Audio.text(now, kAudioDevicePropertyDeviceUID); if Self.kept[uid] != k { Self.kept[uid] = k } }
    }
}

/// Sound in Deskhand's menu: where it goes, and how loud each app is.
enum SoundMenu {
    private final class Act: NSObject { let f: (NSSlider?) -> Void; init(_ f: @escaping (NSSlider?) -> Void) { self.f = f }; @objc func go(_ s: Any) { f(s as? NSSlider) } }
    static func fill(_ m: NSMenu) {
        m.removeAllItems(); let now = Audio.output
        func add(_ t: String, _ a: Act?, on: Bool = false) { let i = NSMenuItem(title: t, action: a == nil ? nil : #selector(Act.go), keyEquivalent: ""); i.target = a; i.representedObject = a; i.state = on ? .on : .off; m.addItem(i) }
        for d in Audio.outputs() { add(Audio.text(d, kAudioObjectPropertyName), Act { _ in Audio.choose(d) }, on: d == now) }
        let apps = Volumes.possible ? Volumes.apps() : []
        if !apps.isEmpty { m.addItem(.separator()); for a in apps { let i = NSMenuItem(); i.view = row(a); m.addItem(i) } }
        m.addItem(.separator()); add("Sound settings…", Act { _ in AppDelegate.shared.showWindow(.sound) })
    }
    private static func row(_ a: AppRef) -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: 28)), i = NSImageView(frame: NSRect(x: 14, y: 5, width: 18, height: 18)), t = NSTextField(labelWithString: a.name), act = Act { s in if let s { Volumes.set(a, s.doubleValue) } }
        i.image = a.icon; t.frame = NSRect(x: 38, y: 5, width: 98, height: 18); t.lineBreakMode = .byTruncatingTail; t.font = .menuFont(ofSize: 0)
        let s = NSSlider(value: Volumes.level(a.id, Store.shared.p), minValue: 0, maxValue: 1, target: act, action: #selector(Act.go)); s.frame = NSRect(x: 142, y: 4, width: 114, height: 20); s.controlSize = .small; s.isContinuous = true; s.setAccessibilityLabel("Volume of \(a.name)")
        objc_setAssociatedObject(s, &key, act, .OBJC_ASSOCIATION_RETAIN); [i, t, s].forEach(v.addSubview); return v
    }
    private static var key = 0
}
