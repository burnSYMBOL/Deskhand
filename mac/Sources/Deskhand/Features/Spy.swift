import AppKit
import CoreMediaIO

/// Says which app starts using the microphone or a camera. macOS tells when that happens, so nothing is looked at in between. Nothing is recorded, and nothing is listened to or looked through.
final class Spy {
    static let shared = Spy()
    private var ears: [Audio.Ear] = [], each: [AudioObjectID: Audio.Ear] = [:], hearing = Set<String>() // on Audio.queue
    private var cams: [CMIOObjectID: CMIOObjectPropertyListenerBlock] = [:], running = Set<CMIOObjectID>(), devices: CMIOObjectPropertyListenerBlock?

    func update() {
        let on = Store.shared.now.spyOn
        Audio.queue.async { [self] in
            if on, ears.isEmpty { ears = [Audio.Ear(Audio.system, Audio.at(kAudioHardwarePropertyProcessObjectList)) { [weak self] in self?.programs() }]; programs(quiet: true); cameras(quiet: true); var a = Self.list; let b: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in self?.cameras() }; devices = b; CMIOObjectAddPropertyListenerBlock(Self.system, &a, Audio.queue, b) }
            else if !on { ears = []; each = [:]; hearing = []; var r = Self.runs, a = Self.list; for (c, b) in cams { CMIOObjectRemovePropertyListenerBlock(c, &r, Audio.queue, b) }; cams = [:]; running = []; if let d = devices { CMIOObjectRemovePropertyListenerBlock(Self.system, &a, Audio.queue, d) }; devices = nil }
        }
    }

    // MARK: Microphone
    private func programs(quiet: Bool = false) {
        guard !ears.isEmpty else { return }; let here = Audio.processes(); for p in each.keys where !here.contains(p) { each[p] = nil }
        for p in here where each[p] == nil { each[p] = Audio.Ear(p, Audio.at(kAudioProcessPropertyIsRunningInput)) { [weak self] in self?.microphone() } }
        microphone(quiet: quiet)
    }
    private func microphone(quiet: Bool = false) {
        guard !ears.isEmpty else { return }; var now: [String: AppRef] = [:]; for p in each.keys where Audio.hears(p) { if let a = Audio.app(p) { now[a.id] = a } }
        let new = now.values.filter { !hearing.contains($0.id) }; hearing = Set(now.keys); if !quiet { for a in new { say(.mic, a) } }
    }

    // MARK: Camera
    private static let system = CMIOObjectID(kCMIOObjectSystemObject), list = at(kCMIOHardwarePropertyDevices), runs = at(kCMIODevicePropertyDeviceIsRunningSomewhere)
    private static func at(_ s: Int) -> CMIOObjectPropertyAddress { .init(mSelector: CMIOObjectPropertySelector(s), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)) }
    static func all() -> [CMIOObjectID] { var a = list, n: UInt32 = 0, used: UInt32 = 0; guard CMIOObjectGetPropertyDataSize(system, &a, 0, nil, &n) == 0, n > 0 else { return [] }; var l = [CMIOObjectID](repeating: 0, count: Int(n) / 4); return CMIOObjectGetPropertyData(system, &a, 0, nil, n, &used, &l) == 0 ? Array(l.prefix(Int(used) / 4)) : [] }
    private static func on(_ c: CMIOObjectID) -> Bool { var a = runs, v: UInt32 = 0, used: UInt32 = 0; return CMIOObjectGetPropertyData(c, &a, 0, nil, 4, &used, &v) == 0 && v != 0 }
    private func cameras(quiet: Bool = false) {
        guard !ears.isEmpty else { return }; let here = Self.all(); var r = Self.runs; for (c, b) in cams where !here.contains(c) { CMIOObjectRemovePropertyListenerBlock(c, &r, Audio.queue, b); cams[c] = nil; running.remove(c) }
        for c in here where cams[c] == nil { let b: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in self?.camera(c) }; cams[c] = b; CMIOObjectAddPropertyListenerBlock(c, &r, Audio.queue, b); if quiet { if Self.on(c) { running.insert(c) } } else { camera(c) } }
    }
    private func camera(_ c: CMIOObjectID) {
        guard !ears.isEmpty else { return }; if !Self.on(c) { running.remove(c); return }; guard running.insert(c).inserted, running.count == 1 else { return } // one camera often shows up as several
        DispatchQueue.global(qos: .userInitiated).async { Thread.sleep(forTimeInterval: 0.7); let a = Self.owner(); DispatchQueue.main.async { self.say(.camera, a) } }
    }
    /// macOS' own menu bar notes who has the camera. That is read once, right after it starts.
    private static func owner() -> AppRef? {
        let t = Process(), o = Pipe(); t.executableURL = URL(fileURLWithPath: "/usr/bin/log"); t.arguments = ["show", "--last", "10s", "--style", "compact", "--predicate", #"subsystem == "com.apple.controlcenter" AND category == "sensor-indicators" AND eventMessage BEGINSWITH "Active activity""#]
        t.standardOutput = o; t.standardError = FileHandle.nullDevice; t.standardInput = FileHandle.nullDevice; guard (try? t.run()) != nil else { return nil }
        let d = o.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit(); guard let id = camera(String(decoding: d, as: UTF8.self)), let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }; return AppRef(url: u)
    }
    /// The latest app with the camera in lines like: Active activity attributions changed to ["cam:com.apple.PhotoBooth"]
    static func camera(_ log: String) -> String? {
        for l in log.split(separator: "\n").reversed() { if let r = l.range(of: "\"cam:", options: .backwards) { let id = l[r.upperBound...].prefix { $0 != "\"" }; if !id.isEmpty { return String(id) } } }; return nil
    }

    static var cameraOn: Bool { all().contains(where: on) }

    // MARK: The note
    enum Kind { case mic, camera }
    private func say(_ k: Kind, _ a: AppRef?) { DispatchQueue.main.async { guard Store.shared.p.spyOn else { return }; Notes.shared.show(Self.note(k, a), for: 7) } }
    static func note(_ k: Kind, _ a: AppRef?) -> Notes.Note {
        let what = k == .mic ? "microphone" : "camera"
        return .init(id: what, symbol: k == .mic ? "mic" : "video", path: a?.path ?? "", title: a.map { "\($0.name) is using the \(what)" } ?? "The \(what) was switched on", text: a == nil ? "macOS didn't say which app it is" : "", button: "Privacy settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(k == .mic ? "Microphone" : "Camera")")!) }
    }
}
