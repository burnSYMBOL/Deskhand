import SwiftUI

struct RootView: View {
    @ObservedObject var nav = Nav.shared
    @ObservedObject var store = Store.shared
    var body: some View {
        if store.p.welcomed {
            HStack(spacing: 0) {
                Sidebar().frame(width: 204)
                Color.line.frame(width: 1)
                Group {
                    switch nav.page {
                    case .overview: OverviewPage()
                    case .windows: WindowsPage()
                    case .mouse: MousePage()
                    case .text: TextPage()
                    case .mission: MissionPage()
                    case .quit: QuitPage()
                    case .internet: InternetPage()
                    case .menubar: MenuBarPage()
                    case .bright: BrightPage()
                    case .night: NightPage()
                    case .sound: SoundPage()
                    case .spy: SpyPage()
                    case .awake: AwakePage()
                    case .battery: BatteryPage()
                    case .uninstall: UninstallPage()
                    case .startup: StartupPage()
                    case .general: GeneralPage()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
            }
            .ignoresSafeArea()
        } else { Welcome().ignoresSafeArea() }
    }
}

struct Sidebar: View {
    private static let battery = Charge.hasBattery
    @ObservedObject var nav = Nav.shared
    @ObservedObject var store = Store.shared
    var body: some View {
        ScrollView(showsIndicators: false) { VStack(alignment: .leading, spacing: 1) {
            ForEach(Page.allCases.filter { $0 != .battery || Shots.on || Self.battery }) { p in
                if p == .windows || p == .menubar || p == .general { Color.clear.frame(height: 10) }
                Button { nav.page = p } label: {
                    HStack(spacing: 10) {
                        Image(systemName: p.symbol).font(.system(size: 14, weight: .medium)).frame(width: 20)
                        Text(p.title).font(.system(size: 13, weight: nav.page == p ? .semibold : .regular))
                        Spacer()
                        if let k = p.key, !store.p[keyPath: k] { Text("Off").font(.system(size: 11)).foregroundStyle(nav.page == p ? .white.opacity(0.8) : .secondary) }
                    }
                    .foregroundStyle(nav.page == p ? .white : .primary)
                    .padding(.horizontal, 10).frame(height: 31)
                    .background(nav.page == p ? Color.brandDeep : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 12) }.padding(.top, 50)
        .frame(maxHeight: .infinity).background(.regularMaterial)
    }
}

struct Welcome: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    @ObservedObject var live = Live.shared
    @State private var login = true
    @State private var bring = true
    private let quit = Imports.quit, blocked = Imports.blocked
    var body: some View {
        HStack(spacing: 0) {
            ZStack { Color.scene; DeskScene(cycle: true).padding(36) }.frame(width: 440)
            VStack(alignment: .leading, spacing: 18) {
                Spacer()
                Text("Set up Deskhand").font(.system(size: 28, weight: .bold))
                Card {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Accessibility permission").font(.system(size: 13, weight: .semibold))
                            Text("Lets Deskhand move and close windows and see selected text. Nothing leaves your Mac.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        if live.trusted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.brand).font(.system(size: 12, weight: .medium)) } else { Button("Allow…") { Trust.ask() } }
                    }.padding(16)
                    Rule()
                    Switch("Open when I log in", nil, $login)
                    if !(quit + blocked).isEmpty {
                        Rule()
                        Switch("Bring over my lists", "\(quit.count) apps from Swift Quit, \(blocked.count) from Radio Silence", $bring)
                    }
                }
                HStack {
                    Spacer()
                    Button("Start using Deskhand") {
                        if bring { Imports.add(quit, to: &Store.shared.p.quitNever); Imports.add(blocked, to: &Store.shared.p.blocked) }
                        Live.shared.setLogin(login)
                        Store.shared.p.welcomed = true
                    }
                    .buttonStyle(.borderedProminent).tint(.brandDeep).controlSize(.large).keyboardShortcut(.defaultAction)
                }
                Spacer()
            }
            .padding(36).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
        }
    }
}

struct OverviewPage: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        FeaturePage(page: .overview) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14)], spacing: 14) {
                ForEach(Page.features) { p in Tile(page: p) }
            }
        }
    }
    struct Tile: View {
        let page: Page
        @ObservedObject var store = Store.shared
        @State private var over = false
        var on: Bool { store.p[keyPath: page.key!] }
        var body: some View {
            VStack(spacing: 0) {
                Button { Nav.shared.page = page } label: {
                    ZStack { Color.scene; art.padding(14).saturation(on ? 1 : 0).opacity(on ? 1 : 0.45) }.frame(height: 128).clipped().contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Open \(page.title)")
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title).font(.system(size: 14, weight: .semibold))
                        Text(status).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Toggle(page.title, isOn: Binding(get: { on }, set: { store.p[keyPath: page.key!] = $0 })).labelsHidden().toggleStyle(.switch).tint(.brand).controlSize(.small)
                }
                .padding(14)
            }
            .background(Color.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(over ? Color.brand : Color.line, lineWidth: over ? 1.5 : 1))
            .onHover { over = $0 }
        }
        var status: String {
            guard on else { return "Off" }
            switch page {
            case .windows: return [store.p.swipeOn ? "Swipe" : nil, store.p.dragOn ? "drag" : nil, store.p.hotkeysOn ? "keyboard" : nil].compactMap { $0 }.joined(separator: ", ")
            case .mouse: return "Wheel turns the usual way"
            case .text: return "\(store.p.barButtons.filter(\.on).count) buttons"
            case .mission: return store.p.mcXQuits ? "The x quits the app" : "The x closes the window"
            case .quit: return store.p.quitOnlyListed ? "Only \(store.p.quitOnly.count) listed" : "All apps except \(store.p.quitNever.count)"
            case .internet: return store.p.blocked.isEmpty ? "Nothing blocked" : "\(store.p.blocked.count) blocked"
            default: return ""
            }
        }
        @ViewBuilder var art: some View {
            switch page {
            case .windows: DeskScene(cycle: false)
            case .mouse: WheelScene()
            case .text: BarPreview().scaleEffect(0.86)
            case .mission: MissionScene()
            case .quit: IconRow(apps: store.p.quitOnlyListed ? store.p.quitOnly : store.p.quitNever, badge: store.p.quitOnlyListed ? "power" : "lock.fill", tint: store.p.quitOnlyListed ? .stop : .brandDeep, empty: "power")
            case .internet: IconRow(apps: store.p.blocked, badge: "wifi.slash", tint: .stop, empty: "network")
            default: EmptyView()
            }
        }
    }
}

struct IconRow: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let apps: [AppRef], badge: String, tint: Color, empty: String
    var body: some View {
        if apps.isEmpty { Image(systemName: empty).font(.system(size: 44, weight: .light)).foregroundStyle(Color.brand) } else {
            HStack(spacing: 12) {
                ForEach(apps.prefix(5)) { a in
                    Image(nsImage: a.icon).resizable().frame(width: 48, height: 48).overlay(alignment: .bottomTrailing) {
                        Image(systemName: badge).font(.system(size: 9, weight: .bold)).foregroundStyle(.white).frame(width: 18, height: 18).background(tint, in: Circle())
                    }
                }
            }
        }
    }
}

/// A small screen that shows where windows go.
struct DeskScene: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    var spot: Spot?
    var cycle: Bool
    @State private var i = 0
    @Environment(\.accessibilityReduceMotion) private var calm
    private let tour: [Spot] = [.left, .full, .topRight, .rightTwoThirds]
    private let timer = Timer.publish(every: 1.6, on: .main, in: .common).autoconnect()
    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height * 1.58), h = w / 1.58
            let area = CGRect(x: 0, y: h * 0.055, width: w, height: h * 0.845)
            let now = spot ?? (cycle ? tour[i % tour.count] : .left)
            let r = now.frame(in: area, gap: max(3, w * 0.014)) ?? area.insetBy(dx: w * 0.22, dy: h * 0.16)
            let mate: Spot? = now == .left ? .right : now == .right ? .left : now == .rightTwoThirds ? .leftThird : now == .leftTwoThirds ? .rightThird : nil
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: w * 0.025).fill(LinearGradient(colors: [Accent.now.deskTop.color, Accent.now.deskBottom.color], startPoint: .topLeading, endPoint: .bottomTrailing))
                Color.black.opacity(0.35).frame(height: h * 0.045)
                if let mate, let m = mate.frame(in: area, gap: max(3, w * 0.014)) { MiniWindow(tint: Color(hex: 0xF4C27A)).frame(width: m.width, height: m.height).offset(x: m.minX, y: m.minY).transition(.opacity) }
                MiniWindow(tint: Accent.now.window.color).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                HStack(spacing: w * 0.012) { ForEach(0..<7, id: \.self) { n in RoundedRectangle(cornerRadius: w * 0.007).fill(.white.opacity(0.35 + 0.07 * Double(n % 4))).frame(width: w * 0.034, height: w * 0.034) } }
                    .padding(w * 0.01).background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: w * 0.015))
                    .frame(width: w, height: h, alignment: .bottom).offset(y: -h * 0.012)
            }
            .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: w * 0.025))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(calm ? nil : .spring(response: 0.42, dampingFraction: 0.82), value: now)
        }
        .onReceive(timer) { _ in if cycle, spot == nil, !calm { i += 1 } }
        .accessibilityHidden(true)
    }
}

struct MiniWindow: View {
    let tint: Color
    var body: some View {
        GeometryReader { g in
            let u = min(g.size.width, g.size.height * 1.4) / 100
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 3 * u) { ForEach([0xFF6B57, 0xF2B14A, 0x54C98B], id: \.self) { Circle().fill(Color(hex: UInt32($0))).frame(width: 5 * u) }; Spacer() }
                    .padding(.horizontal, 5 * u).frame(height: 12 * u).background(tint.opacity(0.35))
                VStack(alignment: .leading, spacing: 6 * u) {
                    Capsule().fill(tint).frame(width: g.size.width * 0.5, height: 6 * u)
                    ForEach([0.85, 0.7, 0.8], id: \.self) { Capsule().fill(Color.black.opacity(0.13)).frame(width: g.size.width * $0 * 0.95, height: 4 * u) }
                }.padding(8 * u)
                Spacer(minLength: 0)
            }
            .background(Color(hex: 0xF7FAF9)).clipShape(RoundedRectangle(cornerRadius: 5 * u)).shadow(color: .black.opacity(0.3), radius: 3 * u, y: u)
        }
    }
}

struct WindowsPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var live = Live.shared
    @State private var over: Spot?
    var body: some View {
        FeaturePage(page: .windows) {
            HStack(alignment: .top, spacing: 16) {
                ZStack { Color.scene; DeskScene(spot: over, cycle: true).padding(20) }.frame(height: 262).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 10) {
                    swipe("arrow.up", "Fill the screen, Dock still showing")
                    swipe("arrow.left", "Left half"); swipe("arrow.right", "Right half")
                    swipe("arrow.up.right", "A corner")
                    swipe("arrow.down", store.p.downMinimizes ? "Minimize" : "Put back where it was")
                    Text("Two fingers, cursor on the title bar").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 4)
                }
                .padding(16).frame(width: 262, height: 262, alignment: .leading)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line))
            }
            Card {
                Switch("Swipe on title bars", nil, $store.p.swipeOn)
                Rule()
                Row(title: "Swiping down") {
                    Picker("Swiping down", selection: $store.p.downMinimizes) { Text("Puts it back").tag(false); Text("Minimizes it").tag(true) }.labelsHidden().fixedSize()
                }
                Rule()
                Switch("Drag windows to screen edges", live.appleTiling ? nil : "Sides, corners, top to fill, bottom for thirds", $store.p.dragOn)
                if live.appleTiling, store.p.dragOn {
                    Notice(symbol: "info.circle", text: "macOS already snaps at the edges, so Deskhand leaves that to it.", tint: .brand, button: "Use Deskhand's instead") {
                        AppleTiling.set(false); live.refresh()
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }
                Rule()
                Switch("Resize neighbors together", "Drag the line between two windows", $store.p.seamOn)
                Rule()
                Row(title: "Hold this to size just one of them") { HeldPicker(name: "Hold this to size just one of them", key: $store.p.seamKey) }
                Rule()
                Switch("Offer a window for the other half", "After one window takes a half, pick what goes beside it", $store.p.pickerOn)
                Rule()
                Row(title: "Space around windows") {
                    Slider(value: $store.p.gap, in: 0...24, step: 2).frame(width: 150).tint(.brand)
                    Text("\(Int(store.p.gap)) pt").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                }
            }
            SectionTitle("Saved layouts")
            LayoutsCard()
            SectionTitle("Always open in the same place")
            HomesCard()
            KeysCard(over: $over)
            SectionTitle("Never use it in")
            AppList(apps: $store.p.snapSkips, empty: "It works in every app. Add one to turn off swipes, edges, shared lines and shortcuts there.")
        }
    }
    func swipe(_ s: String, _ t: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: s).font(.system(size: 13, weight: .bold)).foregroundStyle(Color.brand).frame(width: 28, height: 28).background(Color.brand.opacity(0.14), in: Circle())
            Text(t).font(.system(size: 13))
        }
    }
}

struct HeldPicker: View {
    let name: String
    @Binding var key: HeldKey
    var body: some View { Picker(name, selection: $key) { ForEach(HeldKey.allCases) { Text($0.label).tag($0) } }.labelsHidden().fixedSize() }
}

struct SpotIcon: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let spot: Spot
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3).strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1)
            if let p = spot.part { RoundedRectangle(cornerRadius: 1.5).fill(Color.brand).frame(width: 20 * p.width, height: 13 * p.height).offset(x: 2 + 20 * p.minX, y: 2 + 13 * p.minY) }
            else { Image(systemName: spot == .restore ? "arrow.uturn.backward" : spot == .nextScreen ? "arrow.right" : spot == .pair ? "rectangle.split.2x1" : spot == .minimize ? "minus" : "plus").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.brand).frame(width: 24, height: 17) }
        }.frame(width: 24, height: 17)
    }
}

struct WheelScene: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    var body: some View {
        HStack(spacing: 34) { side("computermouse", "arrow.down", "Wheel down, page down"); side("rectangle.and.hand.point.up.left", "arrow.up", "Fingers up, page down") }
    }
    func side(_ a: String, _ b: String, _ t: String) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) { Image(systemName: a).font(.system(size: 34, weight: .light)); Image(systemName: b).font(.system(size: 17, weight: .bold)).foregroundStyle(Color.brand) }.frame(height: 44)
            Text(t).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
    }
}

struct MousePage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var live = Live.shared
    @ObservedObject var side = WindowSide.shared
    var body: some View {
        FeaturePage(page: .mouse) {
            ZStack { Color.scene; WheelScene().scaleEffect(1.25) }.frame(height: 170).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !live.natural { Notice(symbol: "info.circle", text: "Natural scrolling is off in System Settings, so your mouse already turns the usual way and Deskhand leaves it alone.", tint: .brand) }
            Card { Switch("Include Apple's Magic Mouse", "It scrolls by touch, but most people expect it to act like a mouse", $store.p.magicMouse) }
            Card {
                Row(title: "Pointer speed", note: "Only for mice. The trackpad keeps its own speed") {
                    Slider(value: Binding(get: { log2(store.p.pointerSpeed) }, set: { store.p.pointerSpeed = pow(2, $0) }), in: -2...2, step: 0.25) { Text("Pointer speed") }.labelsHidden().frame(width: 190).tint(.brand)
                    Text(Pointer.label(store.p.pointerSpeed)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .trailing)
                }
                Rule()
                Switch("Smooth scrolling", "The page glides instead of jumping with each step of the wheel", $store.p.smoothOn)
            }
            Text(side.facts.mice.isEmpty ? "No mouse is connected. These settings start working as soon as you connect one." : "Connected: \(side.facts.mice.joined(separator: ", ")).").font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
}

struct MissionScene: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            ForEach(0..<3) { i in
                MiniWindow(tint: [Accent.now.window.color, Color(hex: 0xF4C27A), Color(hex: 0xF08A7A)][i]).aspectRatio(1.4, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 4) { dot("xmark", i == 1 ? .stop : .ink); if i == 1 { dot("power", .ink) } }.offset(x: -8, y: -8)
                    }
            }
        }.frame(maxHeight: 110)
    }
    func dot(_ s: String, _ c: Color) -> some View {
        Image(systemName: s).font(.system(size: 9, weight: .bold)).foregroundStyle(.white).frame(width: 21, height: 21).background(c, in: Circle()).overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
    }
}

struct MissionPage: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        FeaturePage(page: .mission) {
            ZStack { Color.scene; MissionScene().scaleEffect(1.2) }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Card {
                Row(title: "The x button") {
                    Picker("The x button", selection: $store.p.mcXQuits) { Text("Closes the window").tag(false); Text("Quits the app").tag(true) }.labelsHidden().fixedSize()
                }
                Rule()
                Row(title: "Hold this while clicking the x to do the other one") { HeldPicker(name: "Hold this while clicking the x", key: $store.p.mcKey) }
                Rule()
                Switch("Also show a quit button when I point at a window", nil, $store.p.mcShowQuit)
            }
            Button("Open Mission Control") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")) }
        }
    }
}

struct QuitPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var side = WindowSide.shared
    var body: some View {
        FeaturePage(page: .quit) {
            Picker("Which apps", selection: $store.p.quitOnlyListed) { Text("All apps except these").tag(false); Text("Only these apps").tag(true) }
                .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            if store.p.quitOnlyListed {
                AppList(apps: $store.p.quitOnly, empty: "No apps yet, so nothing is quit. Add the ones that should quit with their last window.")
            } else {
                AppList(apps: $store.p.quitNever, empty: "No exceptions. Every app quits with its last window.")
                let extra = Imports.quit.filter { a in !store.p.quitNever.contains { $0.id == a.id } }
                if !extra.isEmpty { Notice(symbol: "tray.and.arrow.down", text: "Swift Quit has \(extra.count) more apps on its list.", tint: .brand, button: "Add them") { Imports.add(extra, to: &store.p.quitNever) } }
            }
            Text("Unity Hub and every Unity editor are added for you, including new versions. Finder never quits. Apps still ask about unsaved work.").font(.system(size: 12.5)).foregroundStyle(.secondary)
            if !side.facts.recent.isEmpty {
                SectionTitle("Just quit")
                Card { ForEach(Array(side.facts.recent.enumerated()), id: \.offset) { i, r in
                    if i > 0 { Rule() }
                    Row(title: r.name) { Text(r.at, style: .time).font(.system(size: 12)).foregroundStyle(.secondary) }
                } }
            }
        }
    }
}

struct GeneralPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var live = Live.shared
    @State private var before: (Prefs, Bool)?
    var body: some View {
        FeaturePage(page: .general) {
            Card {
                Switch("Open when I log in", nil, Binding(get: { live.login }, set: { live.setLogin($0) }))
                Rule()
                Row(title: "Button in the menu bar", note: "Deskhand's icon, the calendar, the battery or all three") { Button("Choose…") { Nav.shared.page = .menubar } }
                Rule()
                Switch("Quit when I close this window", store.p.closeQuits ? "Deskhand ends with its window, and all it does stops until you open it again" : "Off: Deskhand goes on in the menu bar, and everything keeps working", $store.p.closeQuits)
            }
            UpdateCard()
            Card { Row(title: "Accent color", note: "Also the button you point at in the text bar") { AccentPicker() } }
            Card {
                Switch("Keep blocking apps when Deskhand is closed", Guard.settled ? "Also after a restart. macOS lists it under Login Items as Deskhand" : "Move Deskhand to your Applications folder first", $store.p.netStays)
            }
            Card {
                Row(title: "Your settings", note: "Lists, shortcuts, buttons and everything else, in one file") {
                    Button("Save…") { Backup.save() }
                    Button("Restore…") { if let b = Backup.restore() { before = b } }
                }
                if let b = before { Notice(symbol: "checkmark.circle", text: "Your settings were restored.", tint: .brand, button: "Undo") { Backup.put(b.0, b.1); before = nil }.padding(.horizontal, 12).padding(.bottom, 12) }
            }
            Card {
                Row(title: "Accessibility permission", note: "Needed for windows, the text bar, Mission Control and quit on close") {
                    if live.trusted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.brand).font(.system(size: 12.5, weight: .medium)) } else { Button("Allow…") { Trust.ask() } }
                }
            }
            HStack {
                Text("Deskhand \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").foregroundStyle(.secondary)
                Text("Created by [burnSYMBOL.com](https://burnsymbol.com)").foregroundStyle(.secondary).tint(.brand)
                Spacer()
                Button("Quit Deskhand") { NSApp.terminate(nil) }
            }.font(.system(size: 12.5))
        }
    }
}
