import AppKit
import Combine

/// The settings window is a program of its own: this same one, started with --window. When the window closes it ends, and macOS has all its memory back.
/// The two talk through the pipes a program is started with, one line of JSON at a time, so nobody else can listen or join in.
enum Role {
    static let window = CommandLine.arguments.contains("--window")
}

/// What the main program tells the window.
struct Facts: Codable, Equatable {
    struct Quit: Codable, Equatable { var name: String, at: Date }
    var trusted = false, taken: [String] = [], mice: [String] = [], recent: [Quit] = []
    var stops: [String: Int] = [:], lastStop: [String: Date] = [:], used: [String: Int] = [:]
    var awake = Awake.State(), limitTrouble: String?, full = Charge.Full(), layoutNote: String?
    var lowBusy = false, lowTrouble: String?, dataAt: Date?
}
enum ToWindow: Codable { case prefs(Prefs), facts(Facts), show(String?), stopped(pid_t, String, String, Int) }
enum ToMain: Codable { case prefs(Prefs), paused(Bool), watching(Bool), trust, quit, awake(Int?), fullOnce(Bool), limitAgain, clearLog, clearUse, layout(String), layoutSave(String?), restart, lowPower(Bool), lowReady, dataNow, clearData }

/// Lines of JSON over a pipe.
final class Wire<In: Decodable, Out: Encodable> {
    private let out: FileHandle, queue = DispatchQueue(label: "wire")
    private var buffer = Data()
    init(read: FileHandle, write: FileHandle, got: @escaping (In) -> Void, ended: @escaping () -> Void) {
        out = write
        signal(SIGPIPE, SIG_IGN) // the other side may be gone
        read.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; DispatchQueue.main.async(execute: ended); return }
            guard let self else { return }
            self.buffer.append(d)
            while let i = self.buffer.firstIndex(of: 10) {
                let line = Data(self.buffer[self.buffer.startIndex..<i]); self.buffer = Data(self.buffer[(i + 1)...])
                if let m = try? JSONDecoder().decode(In.self, from: line) { DispatchQueue.main.async { got(m) } }
            }
        }
    }
    func flush() { queue.sync {} }
    func send(_ m: Out) { queue.async { [out] in if var d = try? JSONEncoder().encode(m) { d.append(10); try? out.write(contentsOf: d) } } }
}

/// The main program's end.
final class Side {
    static let shared = Side()
    private var task: Process?, wire: Wire<ToMain, ToWindow>?, told: Facts?, telling = false, hearing = false
    private var dataAt: Date?
    private(set) var watching = false // the page with the connections is open
    var open: Bool { task != nil }
    var quitHere: () -> Void = { NSApp.terminate(nil) } // the checks put something else here
    var pid: pid_t { task?.processIdentifier ?? 0 }

    func show(_ page: Page? = nil) {
        if let task {
            // The main program has the click that asked for the window, so it hands over the right to come to the front.
            if let a = NSRunningApplication(processIdentifier: task.processIdentifier) { NSApp.yieldActivation(to: a); a.activate() }
            wire?.send(.show(page?.rawValue)); return
        }
        guard let exe = Bundle.main.executableURL else { return }
        let t = Process(), i = Pipe(), o = Pipe()
        t.executableURL = exe; t.arguments = ["--window"] + (page.map { [$0.rawValue] } ?? []); t.standardInput = i; t.standardOutput = o
        t.terminationHandler = { t in DispatchQueue.main.async { if Side.shared.task === t { Side.shared.closed(); if t.terminationReason == .exit, t.terminationStatus == 0, Store.shared.p.closeQuits { Side.shared.quitHere() } } } }
        let w = Wire<ToMain, ToWindow>(read: o.fileHandleForReading, write: i.fileHandleForWriting, got: { [weak self] in self?.got($0) }, ended: {})
        do { try t.run() } catch { NSLog("Deskhand: the window did not open: \(error.localizedDescription)"); return }
        try? i.fileHandleForReading.close(); try? o.fileHandleForWriting.close() // or this side never hears that the other one ended
        task = t; wire = w; told = nil
        w.send(.prefs(Store.shared.p)); tell()
    }
    func close() { task?.terminate() }
    private func closed() { task = nil; wire = nil; told = nil; watching = false; HotKeys.shared.paused = false }

    private func got(_ m: ToMain) {
        switch m {
        case .prefs(let p): hearing = true; Store.shared.p = p; hearing = false
        case .paused(let on): HotKeys.shared.paused = on
        case .watching(let on): watching = on; tell()
        case .trust: AX.askForTrust()
        case .quit: quitHere()
        case .awake(let n): if let n { Awake.shared.start(n) } else { Awake.shared.stop() }
        case .fullOnce(let on): Charge.once(on)
        case .limitAgain: Charge.update()
        case .clearLog: Journal.shared.clear()
        case .clearUse: BatteryUse.shared.clear()
        case .layout(let id): Layouts.shared.put(id)
        case .layoutSave(let id): Layouts.shared.save(over: id)
        case .lowPower(let on): LowPower.set(on)
        case .lowReady: LowPower.ready()
        case .dataNow: DataUse.shared.refresh { self.dataAt = Date(); self.tell() }
        case .clearData: DataUse.shared.clear()
        case .restart: Updater.startAgain(); quitHere()
        }
    }
    /// The settings changed here, for example from the menu.
    func changed() { if !hearing { wire?.send(.prefs(Store.shared.p)) } }
    /// Something the window shows may have changed. Several changes at once go out together.
    func tell() {
        guard task != nil, !telling else { return }
        telling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
            telling = false
            var f = Facts(trusted: AX.trusted, taken: HotKeys.shared.taken, mice: Pointer.shared.mice, recent: QuitOnClose.shared.recent.map { .init(name: $0.name, at: $0.at) }, used: Passes.shared.used, awake: Awake.shared.now, limitTrouble: Charge.trouble, full: Charge.full, layoutNote: Layouts.shared.note)
            f.lowBusy = LowPower.busy; f.lowTrouble = LowPower.trouble; f.dataAt = dataAt
            if watching { f.stops = Firewall.shared.stops; f.lastStop = Firewall.shared.lastStop }
            if f != told { told = f; wire?.send(.facts(f)) }
        }
    }
    func stopped(_ pid: pid_t, _ proto: String, _ host: String, _ port: Int) { if watching { wire?.send(.stopped(pid, proto, host, port)) } }
}

/// The window's end.
final class WindowSide: ObservableObject {
    static let shared = WindowSide()
    @Published private(set) var facts = Facts()
    func fake(_ f: Facts) { facts = f }
    private var wire: Wire<ToWindow, ToMain>?, hearing = false, bag = Set<AnyCancellable>()
    var ready: (() -> Void)?

    func start() {
        // Only this program writes there: anything else that prints would spoil the lines.
        let out = FileHandle(fileDescriptor: dup(1), closeOnDealloc: true); dup2(2, 1)
        wire = Wire(read: .standardInput, write: out, got: { [weak self] in self?.got($0) }, ended: { exit(0) }) // the main program has ended
        Store.shared.changed.sink { [weak self] _ in if let s = self, !s.hearing { s.send(.prefs(Store.shared.p)) } }.store(in: &bag)
    }
    func send(_ m: ToMain) { wire?.send(m) }
    func finish() -> Never { wire?.flush(); exit(0) }
    private func got(_ m: ToWindow) {
        switch m {
        case .prefs(let p): hearing = true; Store.shared.p = p; hearing = false; ready?(); ready = nil
        case .facts(let f):
            facts = f; Firewall.shared.heard(f.stops, f.lastStop); HotKeys.shared.heardTaken(f.taken)
            if Live.shared.trusted != f.trusted { Live.shared.trusted = f.trusted }
        case .show(let p): AppDelegate.shared.front(p.flatMap(Page.init(rawValue:)))
        case .stopped(let pid, let proto, let host, let port): Traffic.shared.stopped(pid, proto, host, port)
        }
    }
}
