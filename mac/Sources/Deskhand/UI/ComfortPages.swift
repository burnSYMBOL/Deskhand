import CoreMediaIO
import SwiftUI

// MARK: Night light

struct NightPage: View {
    @ObservedObject var store = Store.shared
    private func time(_ k: WritableKeyPath<Prefs, Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: store.p[keyPath: k] / 60, minute: store.p[keyPath: k] % 60, second: 0, of: Date()) ?? Date() }, set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); store.p[keyPath: k] = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
    private func tone(_ c: Double, _ s: Double = 1) -> Color { let t = Night.tint(strong: s, color: c); return Color(.sRGB, red: t[0], green: t[1], blue: t[2]) }
    var body: some View {
        FeaturePage(page: .night) {
            preview.frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line))
            Card {
                Row(title: "Strength", note: "How much of the color lies over the screen") {
                    Slider(value: $store.p.nightStrong, in: 0.05...1) { Text("Strength") }.labelsHidden().frame(width: 230).tint(.brand)
                    Text("\(Int((store.p.nightStrong * 100).rounded()))%").font(.system(size: 13, weight: .medium)).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Rule()
                Row(title: "Color", note: "From yellow to red") {
                    VStack(spacing: 5) {
                        Slider(value: $store.p.nightColor, in: 0...1) { Text("Color") }.labelsHidden().tint(.clear)
                        LinearGradient(colors: [0, 0.25, 0.5, 0.75, 1].map { tone($0) }, startPoint: .leading, endPoint: .trailing).frame(height: 6).clipShape(Capsule()).padding(.horizontal, 6)
                    }.frame(width: 230)
                    RoundedRectangle(cornerRadius: 6).fill(tone(store.p.nightColor, store.p.nightStrong)).frame(width: 44, height: 24).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.line))
                }
            }
            Card {
                Switch("Only at set hours", "Otherwise it stays on until you turn it off", $store.p.nightTimed)
                Rule()
                Row(title: "From") { DatePicker("From", selection: time(\.nightFrom), displayedComponents: .hourAndMinute).labelsHidden(); Text("to").font(.system(size: 13)); DatePicker("To", selection: time(\.nightTo), displayedComponents: .hourAndMinute).labelsHidden() }.disabled(!store.p.nightTimed).opacity(store.p.nightTimed ? 1 : 0.5)
                Rule()
                Row(title: "Shortcut", note: "Turns it on or off from any app") { KeyButton(owner: HotKeys.night) }
                KeyNotice(mine: { $0 == HotKeys.night }).padding(.horizontal, 12).padding(.bottom, 10)
            }
            Text("It covers every screen and never shows up in screenshots. If Night Shift from macOS is on too, both colors add up.").font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { KeyRecorder.shared.leave() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in KeyRecorder.shared.stop() }
    }
    /// The same little desk, without and with the color.
    private var preview: some View {
        HStack(spacing: 0) { desk(Night.none); desk(Night.tint(strong: store.p.nightStrong, color: store.p.nightColor)) }
    }
    private func desk(_ t: [Double]) -> some View {
        func c(_ h: UInt32) -> Color { Color(.sRGB, red: Double(h >> 16 & 255) / 255 * t[0], green: Double(h >> 8 & 255) / 255 * t[1], blue: Double(h & 255) / 255 * t[2]) }
        return         ZStack { LinearGradient(colors: [c(0xBFD7F2), c(0xE9EEF7)], startPoint: .top, endPoint: .bottom)
            RoundedRectangle(cornerRadius: 8).fill(c(0xFFFFFF)).padding(.horizontal, 60).padding(.vertical, 24).overlay(VStack(alignment: .leading, spacing: 8) { ForEach([150.0, 190, 120, 170], id: \.self) { Capsule().fill(c(0xAEB6C4)).frame(width: $0, height: 6) } }) }
    }
}

// MARK: Sound

/// What makes sound right now. Looks only while the page is open.
final class SoundNow: ObservableObject {
    static let shared = SoundNow()
    struct Out: Identifiable, Equatable { let id: AudioObjectID; var name: String, on: Bool, volume: Float? }
    @Published var apps: [AppRef] = []
    @Published var outs: [Out] = []
    @Published var right = Volumes.Right.yes
    private var timer: Timer?
    func start() { guard !Shots.on, timer == nil else { return }; look(); timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.look() }; timer?.tolerance = 0.3 }
    func stop() { timer?.invalidate(); timer = nil }
    func look() {
        Audio.queue.async {
            let a = Volumes.apps(), now = Audio.output, o = Audio.outputs().map { Out(id: $0, name: Audio.text($0, kAudioObjectPropertyName), on: $0 == now, volume: Audio.volume($0)) }, r = Volumes.right
            DispatchQueue.main.async { if self.apps != a { self.apps = a }; if self.outs != o { self.outs = o }; if self.right != r { self.right = r } }
        }
    }
}

struct SoundPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var now = SoundNow.shared
    var body: some View {
        FeaturePage(page: .sound) {
            SectionTitle("Volume of each app")
            if !Volumes.possible { Notice(symbol: "info.circle", text: "This needs macOS 14.2 or later.") }
            else if now.right == .no, !store.p.volumes.isEmpty { Notice(symbol: "hand.raised", text: "macOS doesn't let Deskhand change the sound of other apps. Turn on Deskhand under System Audio Recording.", button: "Open…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!) } }
            Card {
                if now.apps.isEmpty { Text("Nothing is playing. Apps show up here once they make sound.").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 22) }
                ForEach(now.apps) { a in
                    let v = Volumes.level(a.id, store.p)
                    if a.id != now.apps.first?.id { Rule() }
                    HStack(spacing: 12) {
                        Image(nsImage: a.icon).resizable().frame(width: 28, height: 28); Text(a.name).font(.system(size: 13, weight: .medium)).lineLimit(1); Spacer()
                        Image(systemName: v < 0.01 ? "speaker.slash" : "speaker.wave.2").foregroundStyle(.secondary).frame(width: 20)
                        Slider(value: Binding(get: { v }, set: { Volumes.set(a, $0) }), in: 0...1) { Text("Volume of \(a.name)") }.labelsHidden().frame(width: 220).tint(.brand)
                        Text("\(Int((v * 100).rounded()))%").font(.system(size: 12.5, weight: .medium)).monospacedDigit().frame(width: 42, alignment: .trailing)
                    }.padding(.horizontal, 16).padding(.vertical, 8)
                }
            }
            SectionTitle("Output")
            Card {
                ForEach(now.outs) { o in
                    Button { Audio.queue.async { Audio.choose(o.id) }; now.look() } label: {
                        HStack(spacing: 12) { Image(systemName: o.on ? "checkmark.circle.fill" : "circle").foregroundStyle(o.on ? Color.brand : .secondary); Text(o.name).font(.system(size: 13)); Spacer(); if let v = o.volume { Text("\(Int((v * 100).rounded()))%").font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.secondary) } }.padding(.horizontal, 16).padding(.vertical, 9).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(o.on ? .isSelected : [])
                    Rule()
                }
                Switch("Remember the volume of each output", "Headphones and speakers each go back to their own volume when you connect them", $store.p.soundOn)
            }
            Text("For apps below 100%, Deskhand passes the sound on at your volume. Nothing is recorded. macOS calls the permission for this System Audio Recording and asks the first time you move a slider.").font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { now.start() }.onDisappear { now.stop() }
    }
}

// MARK: Camera and microphone

final class SpyNow: ObservableObject {
    static let shared = SpyNow()
    @Published var mic: [AppRef] = []
    @Published var camera = false
    private var timer: Timer?
    func start() { guard !Shots.on, timer == nil else { return }; look(); timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.look() }; timer?.tolerance = 0.3 }
    func stop() { timer?.invalidate(); timer = nil }
    private func look() { Audio.queue.async { var l: [AppRef] = []; for p in Audio.processes() where Audio.hears(p) { if let a = Audio.app(p), !l.contains(a) { l.append(a) } }; let c = Spy.cameraOn; DispatchQueue.main.async { if self.mic != l { self.mic = l }; if self.camera != c { self.camera = c } } } }
}

struct SpyPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var now = SpyNow.shared
    var body: some View {
        FeaturePage(page: .spy) {
            HStack(spacing: 16) {
                tile("mic", "Microphone", now.mic.isEmpty ? "Not in use" : now.mic.map(\.name).joined(separator: ", "), !now.mic.isEmpty)
                tile("video", "Camera", now.camera ? "In use" : "Not in use", now.camera)
            }
            Card { Switch("Tell me when an app starts using them", "A small note in the corner with the app's name", $store.p.spyOn) }
            Card { Row(title: "Who may use them", note: "macOS keeps the list") { Button("Microphone…") { open("Microphone") }; Button("Camera…") { open("Camera") } } }
            Text("Deskhand only hears from macOS that they were switched on. It never listens or looks itself.").font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .onAppear { now.start() }.onDisappear { now.stop() }
    }
    private func open(_ s: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(s)")!) }
    private func tile(_ s: String, _ t: String, _ n: String, _ on: Bool) -> some View {
        Card(pad: 18) { HStack(spacing: 15) { Image(systemName: on ? s + ".fill" : s).font(.system(size: 28, weight: .light)).foregroundStyle(on ? Color.stop : .secondary).frame(width: 40); VStack(alignment: .leading, spacing: 3) { Text(t).font(.system(size: 15, weight: .semibold)); Text(n).font(.system(size: 12.5)).foregroundStyle(on ? Color.stop : .secondary).lineLimit(2) } } }
    }
}

// MARK: Data

struct DataView: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var side = WindowSide.shared
    @State var days: DataUse.Days = [:]
    @State private var sure = false
    @AppStorage("dataSpan", store: Store.defaults) private var span = 1
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect() // only while this page is open
    var body: some View {
        let l = DataUse.rows(days, last: span), top = max(1, l.first?.all ?? 1), down = l.reduce(UInt64(0)) { $0 + $1.down }, up = l.reduce(UInt64(0)) { $0 + $1.up }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle("Count what each app uses", isOn: $store.p.dataOn).toggleStyle(.switch).tint(.brand).controlSize(.small)
                Picker("Time", selection: $span) { Text("Today").tag(1); Text("7 days").tag(7); Text("30 days").tag(30) }.labelsHidden().fixedSize()
                Spacer(); if !l.isEmpty { Text("↓ \(DataUse.text(down))   ↑ \(DataUse.text(up))").monospacedDigit().foregroundStyle(.secondary) }
                Menu { Button("Clear what was counted…") { sure = true }.disabled(days.isEmpty) } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for data")
            }.font(.system(size: 12.5)).padding(.horizontal, 14).frame(height: 44)
            Color.line.frame(height: 1)
            if l.isEmpty {
                VStack(spacing: 8) { Text(store.p.dataOn ? "Nothing counted yet." : "Counting is off.").font(.system(size: 14, weight: .medium)); Text("Shows how much each app downloads and uploads, from when you turn it on.\nKept only on this Mac, for \(DataUse.keep) days.").multilineTextAlignment(.center).font(.system(size: 12.5)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView { LazyVStack(spacing: 0) { ForEach(l) { r in row(r, Double(r.all) / Double(top)) } }.padding(.vertical, 6) }
            }
            Color.line.frame(height: 1)
            Text("With a VPN or a proxy, the same data can count for the app and for the VPN.").font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.card).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line))
        .onAppear { ask() }.onReceive(timer) { _ in ask() }.onChange(of: side.facts.dataAt) { load() }
        .confirmationDialog("Clear what was counted?", isPresented: $sure) { Button("Clear", role: .destructive) { side.send(.clearData); days = [:] } } message: { Text("This can't be undone.") }
    }
    private func ask() { guard !Shots.on else { return }; if store.p.dataOn { side.send(.dataNow) } else { load() } }
    private func load() { guard !Shots.on else { return }; DispatchQueue.global(qos: .userInitiated).async { let d = DataUse.load(); DispatchQueue.main.async { days = d } } }
    private func row(_ r: DataUse.Row, _ part: Double) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: r.app.icon).resizable().frame(width: 26, height: 26); Text(r.app.name).font(.system(size: 13)).lineLimit(1).frame(width: 190, alignment: .leading)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.line.opacity(0.6)); HStack(spacing: 0) { Color.brand.frame(width: g.size.width * part * Double(r.down) / Double(max(1, r.all))); Color.warn.frame(width: g.size.width * part * Double(r.up) / Double(max(1, r.all))) }.clipShape(Capsule()) } }.frame(height: 6)
            Text("↓ \(DataUse.text(r.down))").frame(width: 92, alignment: .trailing); Text("↑ \(DataUse.text(r.up))").frame(width: 92, alignment: .trailing)
        }.font(.system(size: 12.5)).monospacedDigit().padding(.horizontal, 14).frame(height: 40).help(r.app.path).accessibilityElement(children: .combine)
    }
}

// MARK: More on the page "Battery"

/// Low Power Mode, and the batteries of what is connected.
struct LowPowerCard: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var side = WindowSide.shared
    @State private var on = LowPower.on
    var body: some View {
        Card {
            Switch("Low Power Mode", "Slower, but the battery lasts longer. Also in Deskhand's menu", Binding(get: { on }, set: { on = $0; side.send(.lowPower($0)) })).disabled(side.facts.lowBusy)
            Rule()
            Row(title: "Turn it on by itself", note: "Once on each charge, and off again with the charger") {
                if store.p.lowOn { Stepper("At \(store.p.lowAt)%", value: $store.p.lowAt, in: 5...95, step: 5).font(.system(size: 13)).monospacedDigit() }
                Toggle("Turn it on by itself", isOn: Binding(get: { store.p.lowOn }, set: { store.p.lowOn = $0; if $0 { side.send(.lowReady) } })).labelsHidden().toggleStyle(.switch).tint(.brand).controlSize(.small)
            }
            if let t = side.facts.lowTrouble { Notice(symbol: "exclamationmark.triangle", text: t).padding(.horizontal, 12).padding(.bottom, 12) }
            else if !Charge.hasHelper || side.facts.lowBusy { Text(side.facts.lowBusy ? "One moment…" : "macOS asks for your password once, because only an administrator may switch this mode.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 12) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in on = LowPower.on }.onChange(of: side.facts.lowBusy) { _, b in if !b { on = LowPower.on } }
    }
}

struct DevicesCard: View {
    @State var list: [Bluetooth.Device] = []
    @State private var timer: Timer?
    var body: some View {
        Card {
            HStack { Text("Connected devices").font(.system(size: 13.5, weight: .medium)); Spacer() }.padding(.horizontal, 16).padding(.vertical, 11)
            Rule()
            if list.isEmpty { Text("Nothing connected that tells its battery. AirPods, mice, keyboards and other Bluetooth devices show up here.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 14) }
            ForEach(list) { d in HStack(spacing: 12) { Image(systemName: d.symbol).font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 26); Text(d.name).font(.system(size: 13)); Spacer(); Text(d.text).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(d.least <= 15 ? Color.stop : .primary) }.padding(.horizontal, 16).padding(.vertical, 8).accessibilityElement(children: .combine) }
            if !list.isEmpty { Color.clear.frame(height: 5) }
        }
        .onAppear { guard !Shots.on else { return }; read(); timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in read() } }.onDisappear { timer?.invalidate(); timer = nil }
    }
    private func read() { DispatchQueue.global(qos: .userInitiated).async { let l = Bluetooth.read(); DispatchQueue.main.async { list = l } } }
}
