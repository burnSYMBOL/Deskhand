import CPriv
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

// MARK: Menu bar

struct NotchScene: View {
    let on: Bool, round: Bool
    @ObservedObject var paint = Store.shared
    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, 520), bar: CGFloat = 26
            ZStack(alignment: .top) {
                LinearGradient(colors: [Accent.now.window.color, Accent.now.deskTop.color], startPoint: .top, endPoint: .bottom)
                if on { Path(BlackBar.shape(width: w, bar: bar, round: round ? 12 : 0)).fill(.black).frame(width: w, height: bar + (round ? 12 : 0)).scaleEffect(y: -1) }
                UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8).fill(.black).frame(width: 92, height: bar)
                HStack(spacing: 12) { Image(systemName: "apple.logo"); Text("Finder").bold(); Text("File"); Text("Edit"); Spacer(); Image(systemName: "wifi"); Image(systemName: "battery.75"); Text("9:41") }.font(.system(size: 11)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: bar)
            }
            .frame(width: w).clipShape(UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14)).frame(maxWidth: .infinity)
        }.accessibilityHidden(true)
    }
}

struct MenuBarPage: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        FeaturePage(page: .menubar) {
            SectionTitle("Deskhand's button shows")
            HStack(spacing: 12) {
                face("Deskhand", $store.p.menuIcon, .init(hand: true)); face("Calendar", $store.p.calendarOn, MenuButton.faces(only(\.calendarOn), nil, low: false))
                if Shots.on || Charge.hasBattery { face("Battery", $store.p.batteryIcon, .init(hand: false, battery: BatteryWatch.shared.info?.percent ?? 80)) }
            }
            if !store.p.menuIcon, !store.p.calendarOn, !store.p.batteryIcon { Notice(symbol: "info.circle", text: "Without any of them there is no button. Open Deskhand again from Applications to see this window.") }
            ZStack(alignment: .bottom) { Color.scene; NotchScene(on: store.p.blackBar, round: store.p.blackRound).padding(.top, 24) }.frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Card {
                Switch("Black menu bar", "The notch disappears in it", $store.p.blackBar)
                Rule()
                Switch("Round the corners below it", nil, $store.p.blackRound).disabled(!store.p.blackBar)
                Rule()
                Switch("Only on screens with a notch", nil, $store.p.blackNotchOnly).disabled(!store.p.blackBar)
            }
            HStack(alignment: .top, spacing: 16) {
                Card {
                    Switch("Calendar in the menu", "Click Deskhand's button to see the month", $store.p.menuCalendar)
                    Rule()
                    Row(title: "On the button", note: store.p.calendarOn ? nil : "With the calendar on the button") { Picker("On the button", selection: $store.p.calendarText) { Text("The day").tag(false); Text("The date").tag(true) }.labelsHidden().fixedSize() }.disabled(!store.p.calendarOn)
                    Rule()
                    Switch("Week numbers", nil, $store.p.calendarWeeks)
                }
                CalendarView().background(Color.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line))
            }
        }
        .onAppear { BatteryWatch.shared.start() }.onDisappear { BatteryWatch.shared.stop() }
    }
    private func only(_ k: WritableKeyPath<Prefs, Bool>) -> Prefs { var p = Prefs(); p.menuIcon = false; p.batteryIcon = false; p.calendarText = store.p.calendarText; p[keyPath: k] = true; return p }
    /// One of the pictures the button can have. Any of them, or all together.
    private func face(_ name: String, _ on: Binding<Bool>, _ f: MenuButton.Faces) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            VStack(spacing: 9) {
                Image(nsImage: MenuButton.picture(f)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 44).background(Color.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack(spacing: 6) { Image(systemName: on.wrappedValue ? "checkmark.circle.fill" : "circle").foregroundStyle(on.wrappedValue ? Color.brand : .secondary); Text(name) }.font(.system(size: 13, weight: .medium))
            }.padding(10).background(Color.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on.wrappedValue ? Color.brand : Color.line, lineWidth: on.wrappedValue ? 2 : 1)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }
}

// MARK: Keep awake

struct BrightPage: View {
    @ObservedObject var store = Store.shared
    private let can = Shots.on || Bright.possible
    var body: some View {
        FeaturePage(page: .bright) {
            if !can { Notice(symbol: "sun.max", text: "This needs an XDR screen, like the one in a 14 or 16-inch MacBook Pro with Apple silicon. No screen here has that extra light.") }
            Card {
                Row(title: "How bright", note: "A whole white page gets about twice as bright. Smaller bright spots can get more") {
                    HStack(spacing: 8) {
                        Image(systemName: "sun.min").foregroundStyle(.secondary)
                        Slider(value: $store.p.brightLevel, in: Bright.least...Bright.most) { Text("How bright") }.labelsHidden().frame(width: 220).tint(.brand)
                        Image(systemName: "sun.max.fill").foregroundStyle(.secondary)
                    }
                }
                if Shots.on || Charge.hasBattery { Rule(); Switch("Also on battery", "The screen can use about twice the power, so a charge doesn't last as long", $store.p.brightBattery) }
                Rule()
                Row(title: "Shortcut", note: "Turns it on or off from any app") { KeyButton(owner: HotKeys.bright) }
                KeyNotice(mine: { $0 == HotKeys.bright }).padding(.horizontal, 12).padding(.bottom, 10)
            }
            Text("While it is on, the brightness goes all the way up and no longer drops in dim light. Your own brightness comes back when you turn it off. If the screen gets hot, macOS lowers the light by itself.").font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { KeyRecorder.shared.leave() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in KeyRecorder.shared.stop() }
    }
}

struct AwakePage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var side = WindowSide.shared
    var now: Awake.State { side.facts.awake }
    var body: some View {
        FeaturePage(page: .awake) {
            Card(pad: 18) {
                HStack(spacing: 18) {
                    Image(systemName: now.any ? "cup.and.saucer.fill" : "cup.and.saucer").font(.system(size: 40, weight: .light)).foregroundStyle(now.any ? Color.brand : .secondary).frame(width: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(now.any ? "Staying awake" : "Sleeping as usual").font(.system(size: 17, weight: .semibold))
                        Text(now.any ? now.why : "Once on, it stays on until you turn it off or its time is up").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if now.any { Button("Turn off") { side.send(.awake(nil)) }.controlSize(.large) }
                    else { Button("Keep awake") { side.send(.awake(store.p.awakeMinutes)) }.buttonStyle(.borderedProminent).tint(.brandDeep).controlSize(.large) }
                }
            }
            Card {
                Row(title: "For how long") {
                    Picker("For how long", selection: Binding(get: { store.p.awakeMinutes }, set: { store.p.awakeMinutes = $0; if now.on { side.send(.awake($0)) } })) {
                        Text(Awake.label(0)).tag(0); ForEach(Awake.choices, id: \.self) { Text(Awake.label($0)).tag($0) }
                        if store.p.awakeMinutes != 0, !Awake.choices.contains(store.p.awakeMinutes) { Text(Awake.label(store.p.awakeMinutes)).tag(store.p.awakeMinutes) }
                    }.labelsHidden().fixedSize()
                    Stepper("Minutes", value: Binding(get: { store.p.awakeMinutes }, set: { store.p.awakeMinutes = min(max($0, 0), 1440) }), in: 0...1440, step: 15).labelsHidden()
                }
                Rule()
                Switch("Keep the screen on too", nil, $store.p.awakeScreen)
                Rule()
                Switch("Always show the cup in the menu bar", "Otherwise only while the Mac is kept awake. Click it to turn that on or off", $store.p.awakeIcon)
            }
            SectionTitle("Stay awake while these are open")
            AppList(apps: $store.p.awakeApps, empty: "Add an app such as Blender, HandBrake or Unity, and the Mac stays awake until you quit it.")
            Text("Closing the lid still puts a MacBook to sleep.").font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
}

// MARK: Battery

final class BatteryWatch: ObservableObject {
    static let shared = BatteryWatch()
    @Published var info = Charge.Info.read()
    private var source: CFRunLoopSource?
    /// macOS says when the battery changes. Only while the page is open.
    func start() {
        info = Charge.Info.read(); guard source == nil, !Shots.on else { return }
        source = IOPSNotificationCreateRunLoopSource({ _ in BatteryWatch.shared.info = Charge.Info.read() }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }
    func stop() { if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }; source = nil }
}

struct BatteryPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var side = WindowSide.shared
    @ObservedObject var watch = BatteryWatch.shared
    @State private var helper = Charge.hasHelper
    @State private var trouble: String?
    private var way: Charge.Way { Charge.way(store.p.limit) }
    var body: some View {
        FeaturePage(page: .battery) {
            if let i = watch.info {
                Card(pad: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(i.percent)%").font(.system(size: 40, weight: .semibold)).monospacedDigit()
                            Text(i.words(limit: store.p.limitOn && !side.facts.full.on ? store.p.limit : 100)).font(.system(size: 13.5)).foregroundStyle(.secondary)
                            Spacer()
                            if store.p.limitOn, store.p.limit < 100 {
                                if side.facts.full.on {
                                    Text(i.plugged ? "Charging to 100% this time" : "Will charge to 100% when you plug in").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                    Button("Cancel") { side.send(.fullOnce(false)) }.help("Go back to stopping at \(store.p.limit)%")
                                } else if i.percent < 100 { Button("Charge to 100% just once") { side.send(.fullOnce(true)) }.help("The limit comes back by itself afterward") }
                            }
                        }
                        gauge(i)
                    }
                }
                if let t = trouble ?? side.facts.limitTrouble { Notice(symbol: "exclamationmark.triangle", text: t) }
                Card {
                    Row(title: "Stop charging at", note: note) {
                        Slider(value: Binding(get: { Double(store.p.limit) }, set: { store.p.limit = Int($0) }), in: 20...100, step: 5) { Text("Stop charging at") }.labelsHidden().frame(width: 230).tint(.brand)
                        Text("\(store.p.limit)%").font(.system(size: 13, weight: .medium)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    if way == .helper, !helper {
                        Notice(symbol: "lock", text: "Below 80 percent Deskhand needs its small helper with administrator rights.", tint: .brand, button: "Set up…") { trouble = Charge.setUp(); helper = Charge.hasHelper; side.send(.limitAgain) }.padding(.horizontal, 12).padding(.bottom, 12)
                    } else if way == .none { Notice(symbol: "info.circle", text: "This Mac only allows limits from 80 percent.", button: "Use 80%") { store.p.limit = 80 }.padding(.horizontal, 12).padding(.bottom, 12) }
                    if helper {
                        Rule(); Row(title: "Helper", note: "For Low Power Mode and limits below 80%") { Button("Remove…") { if store.p.limit < 80 { store.p.limit = 80 }; store.p.lowOn = false; trouble = Charge.remove(); helper = Charge.hasHelper } }
                    }
                }
                LowPowerCard()
                BatteryUseCard()
                DevicesCard()
                HStack(spacing: 12) {
                    fact("Health", i.health > 0 ? "\(i.health)%" : "–"); fact("Charge cycles", "\(i.cycles)"); fact("Temperature", i.heat > 0 ? String(format: "%.0f °C", i.heat) : "–"); fact(i.watts < 0 ? "Using" : "Charging with", String(format: "%.1f W", abs(i.watts)))
                }
            } else { Notice(symbol: "info.circle", text: "This Mac has no battery.", tint: .brand) }
        }
        .onAppear { watch.start() }.onDisappear { watch.stop() }
    }
    private var note: String {
        switch way {
        case .macOS: store.p.limit >= 100 ? "No limit" : "Also while the Mac sleeps or Deskhand is closed"
        case .helper: "Also while Deskhand is closed. Charging pauses while the Mac sleeps"
        case .none: "Not possible on this Mac"
        }
    }
    private func gauge(_ i: Charge.Info) -> some View {
        GeometryReader { g in
            let w = g.size.width, l = CGFloat(store.p.limit) / 100
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7).fill(Color.line)
                RoundedRectangle(cornerRadius: 7).fill(Color.brandDeep).frame(width: max(14, w * CGFloat(i.percent) / 100))
                if store.p.limitOn, store.p.limit < 100 { Capsule().fill(.primary).frame(width: 3, height: 26).offset(x: w * l - 1.5) }
            }
        }.frame(height: 18).accessibilityElement().accessibilityLabel("Battery \(i.percent) percent")
    }
    private func fact(_ t: String, _ v: String) -> some View { Card(pad: 14) { Text(v).font(.system(size: 18, weight: .semibold)).monospacedDigit(); Text(t).font(.system(size: 12)).foregroundStyle(.secondary) } }
}

// MARK: Uninstall

final class Apps: ObservableObject {
    static let shared = Apps()
    @Published var all: [Uninstall.App] = []
    @Published var sizes: [String: Int64] = [:]
    @Published var picked: Uninstall.App?
    @Published var pieces: [Uninstall.Piece]?
    @Published var keep = Set<String>()
    @Published var done: Uninstall.Done?
    @Published var busy = false
    private var work: Task<Void, Never>?
    func load() {
        work?.cancel()
        work = Task.detached(priority: .utility) {
            let l = Uninstall.apps(); await MainActor.run { self.all = l }
            for a in l { if Task.isCancelled { return }; if let n = Uninstall.size(a.url) { await MainActor.run { self.sizes[a.id] = n } } }
        }
    }
    func stop() { work?.cancel(); work = nil }
    func pick(_ a: Uninstall.App) {
        picked = a; pieces = nil; keep = []; done = nil; let l = all
        Task.detached(priority: .userInitiated) { let p = Uninstall.leftovers(of: a, among: l); await MainActor.run { if self.picked == a { self.pieces = p; self.keep = Set(p.filter { !$0.sure }.map(\.id)) } } }
    }
    func remove() {
        guard let a = picked, let p = pieces else { return }
        busy = true; let run = Uninstall.running(a); run.forEach { $0.terminate() }
        let take = p.filter { !keep.contains($0.id) }.map(\.url)
        func go(_ left: Int) {
            if !Uninstall.running(a).isEmpty { // it may be asking about unsaved work: then nothing is touched
                if left > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { go(left - 1) } } else { busy = false; done = .init(name: a.name, trouble: "\(a.name) is still open. Quit it first, then try again.") }
                return
            }
            done = Uninstall.remove(a, take); busy = false
            if done?.left.contains(a.url) != true { picked = nil; pieces = nil }
            load()
        }
        go(run.isEmpty ? 0 : 40)
    }
}

struct UninstallPage: View {
    @ObservedObject var apps = Apps.shared
    @State private var find = ""
    @State private var by = 0
    @State private var over = false
    private var list: [Uninstall.App] {
        let l = apps.all.filter { find.isEmpty || $0.name.localizedCaseInsensitiveContains(find) }
        return by == 1 ? l.sorted { apps.sizes[$0.id] ?? 0 > apps.sizes[$1.id] ?? 0 } : by == 2 ? l.sorted { $0.used ?? .distantPast < $1.used ?? .distantPast } : l
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHead(page: .uninstall)
            if let d = apps.done { result(d) }
            HStack(alignment: .top, spacing: 14) {
                Card {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("Find an app", text: $find).textFieldStyle(.plain).font(.system(size: 13))
                        Picker("Sort", selection: $by) { Text("Name").tag(0); Text("Size").tag(1); Text("Unused longest").tag(2) }.labelsHidden().fixedSize()
                    }.padding(.horizontal, 12).frame(height: 46)
                    Color.line.frame(height: 1)
                    ScrollView { LazyVStack(spacing: 0) { ForEach(list) { row($0) } }.padding(6) }
                }
                Group { if let a = apps.picked { detail(a) } else { empty } }.frame(width: 372)
            }
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 28)
        .onAppear { if !Shots.on { apps.load() } }.onDisappear { apps.stop() }
        .dropDestination(for: URL.self) { u, _ in if let a = u.first.flatMap(Uninstall.app) { apps.pick(a); return true }; return false } isTargeted: { over = $0 }
    }
    private func row(_ a: Uninstall.App) -> some View {
        let on = apps.picked == a
        return Button { apps.pick(a) } label: {
            HStack(spacing: 11) {
                Image(nsImage: IconCache.icon(a.url.path)).resizable().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(.system(size: 13)).lineLimit(1)
                    Text(a.used.map { "Used \($0.formatted(.relative(presentation: .named)))" } ?? "No record of use").font(.system(size: 11.5)).foregroundStyle(on ? .white.opacity(0.85) : .secondary)
                }
                Spacer(); Text(apps.sizes[a.id].map(bytes) ?? "").font(.system(size: 12)).monospacedDigit().foregroundStyle(on ? .white.opacity(0.85) : .secondary)
            }
            .foregroundStyle(on ? .white : .primary).padding(.horizontal, 10).padding(.vertical, 6).background(on ? Color.brandDeep : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "shippingbox").font(.system(size: 38, weight: .light)).foregroundStyle(Color.brand)
            Text("Pick an app, or drop one here").font(.system(size: 13.5, weight: .medium)); Text("You see everything that would go before anything moves.").font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(over ? Color.brand.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(over ? Color.brand : Color.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
    }
    private func detail(_ a: Uninstall.App) -> some View {
        Card {
            HStack(spacing: 12) {
                Image(nsImage: IconCache.icon(a.url.path)).resizable().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) { Text(a.name).font(.system(size: 15, weight: .semibold)); Text(a.bundleID).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                Spacer()
            }.padding(14)
            Color.line.frame(height: 1)
            if let p = apps.pieces {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        line(a.url, apps.sizes[a.id], nil)
                        ForEach(p.filter(\.sure)) { x in line(x.url, x.size, x.id) }
                        let maybe = p.filter { !$0.sure }
                        if !maybe.isEmpty { Text("Has the same name. Check before you tick it").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.warn).padding(.top, 6); ForEach(maybe) { x in line(x.url, x.size, x.id) } }
                    }.padding(14)
                }
                if p.contains(where: { $0.size == nil }), !Uninstall.fullAccess { Notice(symbol: "lock", text: "macOS guards some of these folders. Full Disk Access lets Deskhand move them.", button: "Allow…") { if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(u) } }.padding(12) }
                Color.line.frame(height: 1)
                HStack {
                    let n = p.filter { !apps.keep.contains($0.id) }.reduce(apps.sizes[a.id] ?? 0) { $0 + ($1.size ?? 0) }
                    Text(bytes(n)).font(.system(size: 13, weight: .medium)).monospacedDigit(); Spacer()
                    Button(Uninstall.running(a).isEmpty ? "Move to Trash" : "Quit and move to Trash") { apps.remove() }.buttonStyle(.borderedProminent).tint(.stop).disabled(apps.busy)
                }.padding(14)
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
    private func line(_ u: URL, _ size: Int64?, _ id: String?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle(u.lastPathComponent, isOn: Binding(get: { id.map { !apps.keep.contains($0) } ?? true }, set: { on in if let id { if on { apps.keep.remove(id) } else { apps.keep.insert(id) } } })).labelsHidden().toggleStyle(.checkbox).disabled(id == nil)
            VStack(alignment: .leading, spacing: 1) { Text(u.lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle); Text((u.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 4); Text(size.map(bytes) ?? "–").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
        }.contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    }
    @ViewBuilder private func result(_ d: Uninstall.Done) -> some View {
        if !d.moved.isEmpty { Notice(symbol: "checkmark.circle", text: "\(d.name): \(d.moved.count) item\(d.moved.count == 1 ? "" : "s") moved to the Trash." + (d.left.isEmpty ? "" : " \(d.left.count) could not be moved."), tint: .brand, button: "Put back") { let l = Uninstall.undo(d); apps.done = l.isEmpty ? nil : .init(name: d.name, left: l, trouble: "\(l.count) items could not be put back. They are still in the Trash."); apps.load() } }
        if let t = d.trouble { Notice(symbol: "exclamationmark.triangle", text: t) } else if d.moved.isEmpty, !d.left.isEmpty { Notice(symbol: "exclamationmark.triangle", text: "macOS didn't let Deskhand move \(d.name).") }
    }
}

// MARK: Startup, processes, services

final class Jobs: ObservableObject {
    static let shared = Jobs()
    @Published var tab = 0 { didSet { if tab != oldValue { again() } } }
    @Published var agents: [Launch.Job] = []
    @Published var services: [Launch.Job] = []
    @Published var running: [Running.Group] = []
    @Published var trouble: String?
    private var timer: Timer?, open = false
    func start() { open = true; again() }
    func stop() { open = false; timer?.invalidate(); timer = nil }
    /// Only the processes keep changing, so only that page looks again, and only while it is open.
    func again() {
        timer?.invalidate(); timer = nil; guard open, !Shots.on else { return }
        load(); if tab == 1 { timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in self.load() }; timer?.tolerance = 0.5 }
    }
    private func load() {
        let t = tab
        DispatchQueue.global(qos: .userInitiated).async {
            if t == 1 { let r = Running.read(); DispatchQueue.main.async { self.running = r } } else { let j = Launch.jobs(service: t == 2); DispatchQueue.main.async { if t == 2 { self.services = j } else { self.agents = j } } }
        }
    }
    func set(_ j: Launch.Job, _ on: Bool) { trouble = Launch.set(j, on: on); load(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.load() } }
}

struct StartupPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var jobs = Jobs.shared
    @State private var by = 0
    @State private var system = false
    @State private var find = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHead(page: .startup)
            Picker("What to show", selection: $jobs.tab) { Text("Startup items").tag(0); Text("Processes").tag(1); Text("Services").tag(2) }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
            if let t = jobs.trouble { Notice(symbol: "exclamationmark.triangle", text: t) }
            if jobs.tab != 1 { Card { Switch("Tell me when something new starts by itself", "A small note with a button to turn it off. macOS tells about new login items itself", $store.p.startNews) } }
            if jobs.tab == 1 { processes } else { list }
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 28)
        .onAppear { jobs.start() }.onDisappear { jobs.stop() }
    }
    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            if jobs.tab == 0 { Card { Row(title: "Apps that open when you log in", note: "macOS only lets System Settings change these") { Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() } } } }
            let l = jobs.tab == 2 ? jobs.services : jobs.agents
            Card {
                if l.isEmpty { Text(jobs.tab == 2 ? "No services besides those of macOS." : "Nothing starts in the background besides macOS.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(16) }
                ScrollView { LazyVStack(spacing: 0) { ForEach(Array(l.enumerated()), id: \.element.id) { i, j in if i > 0 { Rule() }; row(j) } } }
            }
            Text(jobs.tab == 2 ? "Services run for everyone on this Mac, so changing one needs your password. Those of macOS are not shown." : "Turning one off keeps its file, so you can turn it on again at any time.").font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
    private func row(_ j: Launch.Job) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: IconCache.icon(j.app?.path ?? j.program)).resizable().frame(width: 28, height: 28).opacity(j.on ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 1) {
                Text(j.app?.deletingPathExtension().lastPathComponent ?? j.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(j.missing ? "Its program is gone, so it does nothing" : j.label).font(.system(size: 11.5)).foregroundStyle(j.missing ? Color.warn : .secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(!j.on ? "Off" : j.pid != nil ? "Running" : j.atStart ? "Starts by itself" : "When needed").font(.system(size: 12)).foregroundStyle(j.pid != nil ? Color.brand : .secondary)
            Toggle(j.label, isOn: Binding(get: { j.on }, set: { jobs.set(j, $0) })).labelsHidden().toggleStyle(.switch).tint(.brand).controlSize(.small)
        }.padding(.horizontal, 14).padding(.vertical, 8).contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([j.plist]) } }
    }
    private var processes: some View {
        let l = jobs.running.filter { (system || !$0.system) && (find.isEmpty || $0.name.localizedCaseInsensitiveContains(find)) }.sorted { by == 0 ? $0.memory > $1.memory : by == 1 ? $0.cpu > $1.cpu : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return Card {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("Find", text: $find).textFieldStyle(.plain).font(.system(size: 13))
                Toggle("Show macOS's own", isOn: $system).toggleStyle(.checkbox).font(.system(size: 12.5))
                Picker("Sort", selection: $by) { Text("Memory").tag(0); Text("Processor").tag(1); Text("Name").tag(2) }.labelsHidden().fixedSize()
            }.padding(.horizontal, 14).frame(height: 46)
            Color.line.frame(height: 1)
            ScrollView { LazyVStack(spacing: 0) { ForEach(l) { g in proc(g); Rule() } } }
        }
    }
    private func proc(_ g: Running.Group) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: IconCache.icon(g.path)).resizable().frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) { Text(g.name).font(.system(size: 13)).lineLimit(1); if g.procs.count > 1 { Text("\(g.procs.count) processes").font(.system(size: 11)).foregroundStyle(.secondary) } }
            Spacer()
            Text(String(format: "%.1f%%", g.cpu)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(g.cpu > 50 ? Color.warn : .secondary).frame(width: 64, alignment: .trailing)
            Text(bytes(g.memory)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 78, alignment: .trailing)
            Menu { Button("Quit") { act(g, false) }; Button("Force quit") { act(g, true) }; Divider(); Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: g.path)]) } } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for \(g.name)").disabled(!g.mayQuit).opacity(g.mayQuit ? 1 : 0.25)
        }.padding(.horizontal, 14).padding(.vertical, 6)
    }
    private func act(_ g: Running.Group, _ force: Bool) { Running.quit(g, force: force); DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { jobs.again() } }
}
