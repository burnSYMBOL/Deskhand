import SwiftUI

struct InternetPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var traffic = Traffic.shared
    @State private var find = ""
    @State private var tick = 0
    @State private var choosing: AppRef?
    @ObservedObject private var side = WindowSide.shared
    @AppStorage("netView", store: Store.defaults) private var view = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private func isBlocked(_ a: AppRef) -> Bool { store.p.isCut(a) }
    private func flip(_ a: AppRef) { if isBlocked(a) || store.p.waits(a) { store.p.free(a) } else { store.p.block(a) } }
    /// Apps on the map: every blocked one first, then the ones moving the most data.
    private var onMap: [AppRef] {
        let busy = traffic.apps.values.filter { t in !store.p.blocked.contains { $0.id == t.ref.id } }.sorted { $0.total > $1.total }.map(\.ref)
        return Array((store.p.blocked + busy).prefix(20)).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    private var listed: [AppRef] {
        var out = store.p.blocked, ids = Set(out.map(\.id))
        for a in traffic.apps.values.map(\.ref) + AddApp.running() where ids.insert(a.id).inserted { out.append(a) }
        return out.filter { find.isEmpty || $0.name.localizedCaseInsensitiveContains(find) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHead(page: .internet)
            if !store.p.netOn { Notice(symbol: "network", text: "Blocking is off. Every app can use the internet.") }
            HStack(spacing: 10) {
                Picker("Show", selection: $view) { Text("Map").tag(0); Text("Connections").tag(1); Text("Log").tag(2); Text("Data").tag(3) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Toggle("Ask before a new app goes online", isOn: Binding(get: { store.p.askOn }, set: { on in if on { store.p.askKnown = Newcomer.present() }; store.p.askOn = on })).toggleStyle(.switch).tint(.brand).controlSize(.small).font(.system(size: 12.5)).disabled(!store.p.netOn)
                    .help(Reports.allowed ? "A new app is cut off at its first try and stays offline until you answer" : "This account isn't an administrator, so macOS doesn't report every connection and some new apps get online without a question")
                if store.p.askOn { Menu { Button("Ask about the apps I already have too") { store.p.askKnown = [] }; Button("Only ask about apps that are new from now on") { store.p.askKnown = Newcomer.present() } } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for asking") }
            }
            if store.p.askOn, !Reports.allowed { Notice(symbol: "exclamationmark.triangle", text: "Some new apps get online without a question. macOS only reports every connection to administrators, and this account isn't one.") }
            if view == 3 { DataView() } else if view == 2 { JournalView(flip: flip) } else if view == 1 { LinkTable(links: traffic.links, flip: flip, custom: { choosing = $0 }) } else { HStack(spacing: 14) {
                VStack(spacing: 0) {
                    NetMap(apps: onMap, traffic: traffic.apps, blocked: store.p.netOn ? Set(store.p.cut().map(\.id)) : [], history: traffic.history, flip: flip, custom: { choosing = $0 })
                    Speed(history: traffic.history).frame(height: 62)
                }
                .background(Color.scene).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                list.frame(width: 262)
            } }
        }
        .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 20)
        .onAppear { if !Shots.on, view < 2 { traffic.start() } }.onChange(of: view) { _, v in if v >= 2 { traffic.stop() } else { traffic.start() } }.onDisappear { traffic.stop() }
        .onReceive(timer) { _ in tick += 1 }
        .sheet(item: $choosing) { PassEditor(app: $0) }
    }

    private var list: some View {
        Card {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
                TextField("Find an app", text: $find).textFieldStyle(.plain).font(.system(size: 13))
            }.padding(.horizontal, 12).frame(height: 38)
            Color.line.frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(listed) { a in
                        let cut = isBlocked(a), waits = store.p.waits(a), off = cut || waits, t = traffic.apps[a.id], pass = store.p.pass(a.id)
                        HStack(spacing: 10) {
                            Image(nsImage: a.icon).resizable().frame(width: 26, height: 26).saturation(off ? 0.1 : 1)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                if waits { Text("Waits for your answer").font(.system(size: 11)).foregroundStyle(Color.stop) }
                                else if cut { Text(stops(a)).font(.system(size: 11)).foregroundStyle(Color.stop) }
                                else if let pass { Text(pass.text(used: side.facts.used[pass.id] ?? 0)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.warn).lineLimit(1) }
                                else if let t, t.down + t.up > 1 { Text("↓ \(Traffic.rate(t.down))  ↑ \(Traffic.rate(t.up))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer(minLength: 4)
                            if cut || pass != nil {
                                Menu { PassItems(app: a) { choosing = $0 } } label: { Image(systemName: "clock").font(.system(size: 13)).foregroundStyle(pass != nil ? Color.warn : .secondary) }
                                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Let \(a.name) online for a while").accessibilityLabel("Let \(a.name) online for a while")
                            }
                            Toggle("\(a.name) may use the internet", isOn: Binding(get: { !off }, set: { _ in flip(a) })).labelsHidden().toggleStyle(.switch).tint(.brand).controlSize(.mini)
                        }
                        .padding(.horizontal, 12).frame(height: 44)
                    }
                }.padding(.vertical, 4)
            }
            Color.line.frame(height: 1)
            HStack {
                Menu {
                    Button("Choose from Applications…") { AddApp.choose { store.p.block($0) } }
                    let extra = Imports.blocked.filter { x in !store.p.blocked.contains { $0.id == x.id } }
                    if !extra.isEmpty { Button("Bring over \(extra.count) from Radio Silence") { Imports.add(extra, to: &store.p.blocked) } }
                    if !store.p.blocked.isEmpty { Divider(); Button("Let everything back on") { store.p.blocked = []; store.p.passes = [] } }
                } label: { Label("Block an app", systemImage: "plus") }.menuStyle(.button).fixedSize()
                Spacer()
            }.padding(10)
        }
    }
    private func stops(_ a: AppRef) -> String {
        let n = Firewall.shared.stops[a.id] ?? 0
        return n == 0 ? "Blocked" : "Blocked, \(n) \(n == 1 ? "try" : "tries") stopped"
    }
}

/// The internet in the middle, apps around it. Dots move along a line while data does; a blocked app's line is cut.
struct NetMap: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let apps: [AppRef]
    let traffic: [String: Traffic.App]
    let blocked: Set<String>
    let history: [(down: Double, up: Double)]
    let flip: (AppRef) -> Void
    let custom: (AppRef) -> Void
    @State private var over: String?
    @Environment(\.accessibilityReduceMotion) private var calm

    /// Spots on one oval, or two when there are many apps.
    static func place(_ n: Int, _ size: CGSize) -> [CGPoint] {
        let c = CGPoint(x: size.width / 2, y: size.height / 2 - 4)
        let rx = size.width / 2 - 46, ry = size.height / 2 - 60
        let two = n > 11
        return (0..<n).map { i in
            let a = Double(i) / Double(max(n, 1)) * 2 * .pi - .pi / 2
            let k = two && i % 2 == 1 ? 0.64 : 1.0
            return CGPoint(x: c.x + rx * k * cos(a), y: c.y + ry * k * sin(a))
        }
    }

    var body: some View {
        GeometryReader { g in
            let spots = Self.place(apps.count, g.size), mid = CGPoint(x: g.size.width / 2, y: g.size.height / 2 - 4)
            ZStack {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: calm)) { t in
                    Canvas { ctx, _ in
                        let now = t.date.timeIntervalSinceReferenceDate
                        for r in [62.0, 104, 150, 200] { ctx.stroke(Path(ellipseIn: CGRect(x: mid.x - r * 1.18, y: mid.y - r, width: r * 2.36, height: r * 2)), with: .color(.brand.opacity(0.10)), lineWidth: 1) }
                        for (i, a) in apps.enumerated() { line(ctx, from: spots[i], to: mid, app: a, time: now, hot: over == a.id) }
                    }
                }
                Hub(down: history.last?.down ?? 0, up: history.last?.up ?? 0).position(mid)
                ForEach(Array(apps.enumerated()), id: \.element.id) { i, a in
                    node(a).frame(height: 84, alignment: .top).position(x: spots[i].x, y: spots[i].y + 18)
                }
                if apps.isEmpty { Text("Apps appear here as soon as they use the internet.").font(.system(size: 12.5)).foregroundStyle(.secondary).position(x: mid.x, y: mid.y + 84) }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: apps.map(\.id))
        }
        .frame(minHeight: 300)
    }

    private func line(_ ctx: GraphicsContext, from p: CGPoint, to m: CGPoint, app: AppRef, time: Double, hot: Bool) {
        let d = hypot(m.x - p.x, m.y - p.y)
        guard d > 80 else { return }
        func at(_ s: CGFloat) -> CGPoint { CGPoint(x: p.x + (m.x - p.x) * s / d, y: p.y + (m.y - p.y) * s / d) }
        // Start where the line leaves the icon, or the name under it when the line goes down.
        let ux = abs(m.x - p.x) / d, uy = (m.y - p.y) / d
        let s0: CGFloat = uy > 0.05 ? max(30, min(50 / max(ux, 0.01), 62 / uy)) : 30, len = d - 46 - s0
        guard len > 10 else { return }
        let a = at(s0), b = at(d - 46)
        if blocked.contains(app.id) {
            let cut = at(s0 + len * 0.42)
            var path = Path(); path.move(to: a); path.addLine(to: cut)
            ctx.stroke(path, with: .color(.stop.opacity(0.85)), style: .init(lineWidth: 2, lineCap: .round, dash: [2, 6]))
            // The wall the line runs into, square to it. It thickens for a moment after each stopped try.
            let since = Firewall.shared.lastStop[app.id].map { -$0.timeIntervalSinceNow } ?? 9
            let hit = max(0, 1 - since / 1.2), n = CGPoint(x: -(m.y - p.y) / d, y: (m.x - p.x) / d), h = 11 + 4 * hit
            var wall = Path(); wall.move(to: CGPoint(x: cut.x - n.x * h, y: cut.y - n.y * h)); wall.addLine(to: CGPoint(x: cut.x + n.x * h, y: cut.y + n.y * h))
            ctx.stroke(wall, with: .color(.stop), style: .init(lineWidth: 4 + 4 * hit, lineCap: .round))
            return
        }
        let t = traffic[app.id], down = t?.down ?? 0, up = t?.up ?? 0
        var path = Path(); path.move(to: a); path.addLine(to: b)
        let busy = min(1, log10(1 + (down + up) / 200) / 4)
        ctx.stroke(path, with: .color(.brand.opacity(0.22 + 0.4 * busy + (hot ? 0.3 : 0))), lineWidth: 1.2 + 2.2 * busy)
        func dots(_ rate: Double, inward: Bool, _ color: Color) {
            guard rate > 60 else { return }
            let k = min(1, log10(1 + rate / 200) / 4), n = 1 + Int(k * 5), speed = 0.25 + k * 0.7
            for i in 0..<n {
                let f = (time * speed + Double(i) / Double(n) + Double(abs(app.id.hashValue % 97)) / 97).truncatingRemainder(dividingBy: 1)
                let c = at(s0 + len * (inward ? f : 1 - f)), r = 2.4 + 1.6 * k
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(color))
            }
        }
        dots(down, inward: false, .brand); dots(up, inward: true, .warn)
    }

    private func node(_ a: AppRef) -> some View {
        let off = blocked.contains(a.id), t = traffic[a.id]
        return Button { flip(a) } label: {
            VStack(spacing: 3) {
                Image(nsImage: a.icon).resizable().frame(width: 42, height: 42).saturation(off ? 0 : 1).opacity(off ? 0.6 : 1)
                    .overlay(alignment: .bottomTrailing) {
                        if !off, over != a.id, paint.p.pass(a.id) != nil {
                            Image(systemName: "clock.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(Color(hex: 0xA86400), in: Circle())
                        } else if off || over == a.id {
                            Image(systemName: off ? (over == a.id ? "wifi" : "wifi.slash") : "wifi.slash").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 20, height: 20).background(off && over == a.id ? Color.brandDeep : Color(hex: 0xD9432F), in: Circle())
                        }
                    }
                Text(over == a.id ? (off ? "Let back on" : "Cut off") : a.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(off ? Color.stop : .primary)
                if !off, let t, t.down + t.up > 60, over != a.id { Text(Traffic.rate(t.down + t.up)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary) }
            }
            .frame(width: 88).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .contextMenu { if paint.p.blocked.contains(where: { $0.id == a.id }) { PassItems(app: a, custom: custom) } else { Button("Cut off \(a.name)") { flip(a) } } }
        .buttonStyle(.plain).onHover { over = $0 ? a.id : (over == a.id ? nil : over) }
        .accessibilityLabel(off ? "\(a.name), blocked. Let back on" : "\(a.name). Cut off")
    }
}

struct Hub: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let down: Double, up: Double
    var body: some View {
        ZStack {
            Circle().fill(Color.brandDeep)
            Image(systemName: "globe").font(.system(size: 36, weight: .light)).foregroundStyle(.white)
        }
        .frame(width: 78, height: 78).overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
        .accessibilityLabel("Internet. \(Traffic.rate(down)) down, \(Traffic.rate(up)) up")
    }
}

/// The last minute of everything coming in and going out.
struct Speed: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let history: [(down: Double, up: Double)]
    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let top = max(50_000, history.map { max($0.down, $0.up) }.max() ?? 0)
                func draw(_ v: [Double], _ c: Color, fill: Bool) {
                    var p = Path()
                    for (i, x) in v.enumerated() {
                        let q = CGPoint(x: size.width * CGFloat(i) / CGFloat(v.count - 1), y: size.height - 1 - (size.height - 24) * x / top)
                        if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                    }
                    if fill { var f = p; f.addLine(to: CGPoint(x: size.width, y: size.height)); f.addLine(to: CGPoint(x: 0, y: size.height)); f.closeSubpath(); ctx.fill(f, with: .color(c.opacity(0.16))) }
                    ctx.stroke(p, with: .color(c), lineWidth: 1.5)
                }
                draw(history.map(\.down), .brand, fill: true); draw(history.map(\.up), .warn, fill: false)
            }
            HStack(spacing: 14) {
                Label("\(Traffic.rate(history.last?.down ?? 0)) down", systemImage: "arrow.down").foregroundStyle(Color.brand)
                Label("\(Traffic.rate(history.last?.up ?? 0)) up", systemImage: "arrow.up").foregroundStyle(Color.warn)
            }.font(.system(size: 11.5, weight: .medium)).monospacedDigit().padding(.leading, 14).padding(.top, 4)
        }
    }
}
