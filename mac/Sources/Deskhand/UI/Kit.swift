import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { NSColor(Color(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)) })
    }
    /// Blocked, closed, quit.
    static let stop = Color(light: 0xD9432F, dark: 0xFF6B57)
    static let warn = Color(light: 0xA86400, dark: 0xF2B14A)
    static let ink = Color(hex: 0x171A21)
    static let page = Color(light: 0xF4F5F7, dark: 0x15171C)
    static let card = Color(light: 0xFFFFFF, dark: 0x1E2128)
    static let line = Color(light: 0xDEE1E6, dark: 0x2E323B)
}

enum Page: String, CaseIterable, Identifiable {
    case overview, windows, mouse, text, mission, quit, internet, menubar, bright, night, sound, awake, battery, spy, uninstall, startup, general
    var id: String { rawValue }
    static let features: [Page] = [.windows, .mouse, .text, .mission, .quit, .internet]
    var title: String {
        switch self {
        case .overview: "Overview"; case .windows: "Windows"; case .mouse: "Mouse"; case .text: "Text bar"
        case .mission: "Mission Control"; case .quit: "Quit on close"; case .internet: "Internet"; case .menubar: "Menu bar"; case .bright: "Extra bright"; case .night: "Night light"; case .sound: "Sound"; case .spy: "Camera & mic"; case .awake: "Keep awake"; case .battery: "Battery"; case .uninstall: "Uninstall"; case .startup: "Startup"; case .general: "General"
        }
    }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"; case .windows: "rectangle.split.2x1"; case .mouse: "computermouse"; case .text: "text.cursor"
        case .mission: "macwindow.on.rectangle"; case .quit: "power"; case .internet: "network"; case .menubar: "menubar.rectangle"; case .bright: "sun.max"; case .night: "moon"; case .sound: "speaker.wave.2"; case .spy: "video"; case .awake: "cup.and.saucer"; case .battery: "battery.75percent"; case .uninstall: "trash"; case .startup: "bolt"; case .general: "gearshape"
        }
    }
    var blurb: String {
        switch self {
        case .overview: ""
        case .windows: "Swipe a title bar with two fingers, drag to an edge, or use the keyboard."
        case .mouse: "A mouse wheel turns the usual way. Your trackpad keeps its natural direction."
        case .text: "Select text in any app and a small bar appears next to it."
        case .mission: "Every window in Mission Control gets a close button."
        case .quit: "Closing an app's last window quits the app."
        case .internet: "See what's online. Cut an app off, or let it back on."
        case .menubar: "What Deskhand's button shows, a calendar, and a black bar that hides the notch."
        case .bright: "Uses the light your screen keeps back for HDR video, for everything."
        case .night: "A warm color over the whole screen, as strong and as red as you like."
        case .sound: "A volume for each app, and outputs that remember theirs."
        case .spy: "See which app uses your camera or microphone."
        case .awake: "Stops the Mac from falling asleep, for as long as you like."
        case .battery: "Stop charging before 100% so the battery lasts longer."
        case .uninstall: "Remove an app together with the files it left elsewhere."
        case .startup: "What starts by itself, and what is running now."
        case .general: ""
        }
    }
    var key: WritableKeyPath<Prefs, Bool>? {
        switch self {
        case .windows: \.snapOn; case .mouse: \.mouseOn; case .text: \.barOn; case .mission: \.mcOn; case .quit: \.quitOn; case .internet: \.netOn; case .battery: \.limitOn; case .bright: \.brightOn; case .night: \.nightOn
        default: nil
        }
    }
}

final class Nav: ObservableObject { static let shared = Nav(); @Published var page = Page.overview }

struct Card<C: View>: View {
    var pad: CGFloat = 0
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(pad).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line, lineWidth: 1))
    }
}

struct Row<R: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var right: R
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            right
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }
}

struct Switch: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let title: String
    var note: String?
    @Binding var on: Bool
    init(_ title: String, _ note: String? = nil, _ on: Binding<Bool>) { self.title = title; self.note = note; _on = on }
    var body: some View { Row(title: title, note: note) { Toggle(title, isOn: $on).labelsHidden().toggleStyle(.switch).tint(.brand).controlSize(.small) } }
}

struct Rule: View { var body: some View { Color.line.frame(height: 1).padding(.leading, 16) } }

struct Notice: View {
    let symbol: String, text: String
    var tint = Color.warn
    var button: String?
    var act: () -> Void = {}
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
            Text(text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let button { Button(button, action: act) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The notices a page needs: permission missing, or another app already doing the same job.
struct Notices: View {
    let page: Page
    @ObservedObject var live = Live.shared
    @ObservedObject var store = Store.shared
    var body: some View {
        VStack(spacing: 8) {
            if !live.trusted, ![.internet, .menubar, .bright, .night, .sound, .spy, .awake, .battery].contains(page) {
                Notice(symbol: "hand.raised", text: "Deskhand needs Accessibility permission before it can touch other apps' windows.", button: "Allow…") { Trust.ask() }
            }
            ForEach(live.rivals.filter { (page == .overview || $0.does == page.rawValue) && ($0.does != "menubar" || store.p.blackBar) && ($0.does != "battery" || store.p.limitOn) && ($0.does != "bright" || store.p.brightOn) }) { r in
                Notice(symbol: "exclamationmark.triangle", text: "\(r.name) is running and does the same job, so both will react.", button: "Quit \(r.name)") { live.quit(r) }
            }
        }
    }
}

enum Trust {
    static func ask() {
        if Role.window { WindowSide.shared.send(.trust) } else { AX.askForTrust() }
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }
}

struct FeaturePage<C: View>: View {
    let page: Page
    @ObservedObject var store = Store.shared
    @ViewBuilder var content: C
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHead(page: page)
                Notices(page: page)
                VStack(alignment: .leading, spacing: 16) { content }
                    .opacity(page.key.map { store.p[keyPath: $0] } ?? true ? 1 : 0.45)
            }
            .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 28)
            .frame(maxWidth: 860).frame(maxWidth: .infinity)
        }
    }
}

struct PageHead: View {
    let page: Page
    @ObservedObject var store = Store.shared
    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(page.title).font(.system(size: 24, weight: .bold))
                if !page.blurb.isEmpty { Text(page.blurb).font(.system(size: 13.5)).foregroundStyle(.secondary) }
            }
            Spacer()
            if let k = page.key {
                Toggle(page.title, isOn: Binding(get: { store.p[keyPath: k] }, set: { store.p[keyPath: k] = $0 })).labelsHidden().toggleStyle(.switch).tint(.brand).controlSize(.large)
            }
        }
    }
}

struct SectionTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 13, weight: .semibold)).padding(.top, 6) }
}

/// An editable list of apps, with a menu of running ones and a file picker.
struct AppList: View {
    @Binding var apps: [AppRef]
    let empty: String
    var body: some View {
        Card {
            if apps.isEmpty { Text(empty).font(.system(size: 12.5)).foregroundStyle(.secondary).padding(16) }
            ForEach(apps) { a in
                HStack(spacing: 11) {
                    Image(nsImage: a.icon).resizable().frame(width: 28, height: 28).opacity(a.isInstalled ? 1 : 0.4)
                    Text(a.name).font(.system(size: 13))
                    Spacer()
                    Button { apps.removeAll { $0.id == a.id } } label: { Image(systemName: "minus.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Remove \(a.name)").accessibilityLabel("Remove \(a.name)")
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                Rule()
            }
            HStack { AddApp { a in if !apps.contains(where: { $0.id == a.id }) { apps.append(a) } }; Spacer() }.padding(12)
        }
    }
}

struct AddApp: View {
    let add: (AppRef) -> Void
    var body: some View {
        Menu {
            ForEach(Self.running()) { a in Button { add(a) } label: { Label { Text(a.name) } icon: { Image(nsImage: Self.small(a.icon)) } } }
            Divider()
            Button("Choose from Applications…") { Self.choose(add) }
        } label: { Label("Add app", systemImage: "plus") }
        .menuStyle(.button).fixedSize()
    }
    static func small(_ i: NSImage) -> NSImage { let n = i.copy() as! NSImage; n.size = NSSize(width: 16, height: 16); return n }
    static func running() -> [AppRef] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current && $0.bundleIdentifier != Bundle.main.bundleIdentifier }.compactMap(AppRef.init(running:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    static func choose(_ add: (AppRef) -> Void) {
        let o = NSOpenPanel()
        o.directoryURL = URL(fileURLWithPath: "/Applications"); o.allowedContentTypes = [.application, .unixExecutable]; o.allowsMultipleSelection = true
        if o.runModal() == .OK { o.urls.map(AppRef.init(url:)).forEach(add) }
    }
}
