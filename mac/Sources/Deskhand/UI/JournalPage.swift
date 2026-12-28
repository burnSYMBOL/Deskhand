import SwiftUI

/// The log, under the Internet page: programs on the left, where the chosen one connected on the right.
struct JournalView: View {
    @ObservedObject var store = Store.shared
    let flip: (AppRef) -> Void
    @State var all: [Visit] = []
    @State var picked: String?
    @State private var find = ""
    @State private var size = -1
    @State private var makers: [String: Maker] = [:]
    @State private var sure = false
    @AppStorage("logSpan", store: Store.defaults) private var span = 1
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect() // only while this page is open

    private var groups: [Journal.Group] {
        let f = find.trimmingCharacters(in: .whitespaces)
        return Journal.groups(all, since: Journal.spans[min(span, 4)].1).filter { g in f.isEmpty || g.app.name.localizedCaseInsensitiveContains(f) || g.visits.contains { $0.host.localizedCaseInsensitiveContains(f) || "\($0.port)" == f } }
    }
    private func reload() {
        let n = ((try? FileManager.default.attributesOfItem(atPath: Journal.file.path))?[.size] as? Int) ?? 0
        guard n != size else { return }; size = n
        DispatchQueue.global(qos: .userInitiated).async {
            let v = Journal.load(); DispatchQueue.main.async { all = v }
            for p in Set(v.map(\.path)) where !Newcomer.isApple(p) { let m = Maker.of(p); DispatchQueue.main.async { if makers[p] != m { makers[p] = m } } }
        }
    }

    var body: some View {
        let g = groups, now = g.first { $0.id == picked } ?? g.first
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle("Keep a log", isOn: $store.p.logOn).toggleStyle(.switch).tint(.brand).controlSize(.small)
                Picker("Time", selection: $span) { ForEach(0..<Journal.spans.count, id: \.self) { Text(Journal.spans[$0].0).tag($0) } }.labelsHidden().fixedSize()
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
                TextField("Find an app, address or port", text: $find).textFieldStyle(.plain)
                Menu {
                    Button("Save as a spreadsheet…") { save() }.disabled(all.isEmpty)
                    Button("Clear the log…") { sure = true }.disabled(all.isEmpty)
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for the log")
            }.font(.system(size: 12.5)).padding(.horizontal, 14).frame(height: 44)
            Color.line.frame(height: 1)
            if g.isEmpty {
                VStack(spacing: 8) {
                    Text(all.isEmpty ? (store.p.logOn ? "Nothing has connected yet." : "The log is off.") : find.isEmpty ? "Nothing connected in this time." : "Nothing matches “\(find)”.").font(.system(size: 14, weight: .medium))
                    if all.isEmpty { Text("The log notes which app connected where and when, up to 30 days back.\nIt never leaves this Mac.").multilineTextAlignment(.center).font(.system(size: 12.5)).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollView { LazyVStack(spacing: 2) { ForEach(g) { x in row(x, x.id == now?.id) } }.padding(6) }.frame(width: 300)
                    Color.line.frame(width: 1)
                    if let now { detail(now) }
                }
            }
            Color.line.frame(height: 1)
            Text("Unknown isn't the same as harmful, and this list can't spot a virus by itself. If something looks wrong, cut it off here, then check the app.").font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.card).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line))
        .onAppear { if !Shots.on { reload() } }.onReceive(timer) { _ in if !Shots.on { reload() } }
        .confirmationDialog("Clear the whole log?", isPresented: $sure) { Button("Clear", role: .destructive) { WindowSide.shared.send(.clearLog); all = []; size = -1 } } message: { Text("This can't be undone.") }
    }
    private func chips(_ g: Journal.Group) -> [(String, Color)] {
        var c: [(String, Color)] = []
        if g.new { c.append(("New", .brand)) }
        if g.incoming { c.append(("Came in", .warn)) }
        if !Newcomer.isApple(g.app.path), (makers[g.app.path] ?? Maker.seen(g.app.path)) == .nobody { c.append(("No known maker", .warn)) }
        return c
    }
    private func row(_ g: Journal.Group, _ on: Bool) -> some View {
        Button { picked = g.id } label: {
            HStack(spacing: 10) {
                Image(nsImage: g.app.icon).resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(g.app.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    HStack(spacing: 4) { ForEach(chips(g), id: \.0) { c in Text(c.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(c.1).padding(.horizontal, 5).padding(.vertical, 1.5).background(c.1.opacity(0.14), in: Capsule()) } }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(g.n.formatted()).font(.system(size: 12)).monospacedDigit()
                    Text(Self.time(g.last)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 8).frame(height: 44).background(on ? Color.brand.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(g.app.name), \(g.n) connections")
    }
    private func detail(_ g: Journal.Group) -> some View {
        let off = store.p.isCut(g.app), apple = Newcomer.isApple(g.app.path)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(apple ? "Part of macOS" : (makers[g.app.path] ?? Maker.seen(g.app.path))?.text ?? " ").font(.system(size: 12.5, weight: .medium))
                    Text((g.app.path as NSString).abbreviatingWithTildeInPath).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(g.app.path)
                }
                Spacer(minLength: 8)
                if !g.app.path.isEmpty { Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: g.app.path)]) } label: { Image(systemName: "folder") }.help("Show in Finder").accessibilityLabel("Show \(g.app.name) in Finder") }
                if !apple { Button(off ? "Let back on" : "Cut off") { flip(g.app) } }
            }.padding(.horizontal, 14).frame(height: 52)
            Color.line.frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(g.visits.prefix(500).enumerated()), id: \.offset) { i, v in
                        HStack(spacing: 10) {
                            Image(systemName: v.stopped ? "xmark" : v.incoming ? "arrow.down.left" : "arrow.up.right").font(.system(size: 10, weight: .bold)).foregroundStyle(v.stopped ? Color.stop : v.incoming ? .warn : .brand).frame(width: 12).help(v.stopped ? "Stopped" : v.incoming ? "Came in from outside" : "Went out")
                            Text(v.host.isEmpty ? (v.stopped ? "Stopped before it said where" : "Too short to see where") : HostNames.shared.name(v.host) ?? v.host).lineLimit(1).truncationMode(.middle).foregroundStyle(v.host.isEmpty ? .secondary : .primary).help(v.host).textSelection(.enabled)
                            Spacer(minLength: 6)
                            Text(v.port == 0 ? "" : Link.services[v.port].map { String(v.port) + " " + $0 } ?? String(v.port)).foregroundStyle(.secondary).lineLimit(1)
                            Text(v.n > 1 ? "×\(v.n)" : "").foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                            Text(Self.time(v.at)).foregroundStyle(.secondary).frame(width: 74, alignment: .trailing)
                        }.font(.system(size: 12)).monospacedDigit().padding(.horizontal, 14).frame(height: 28).background(i % 2 == 1 ? Color.line.opacity(0.35) : .clear)
                    }
                }
            }
        }
    }
    static func time(_ d: Date) -> String { Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.month(.abbreviated).day().hour()) }
    private func save() {
        let p = NSSavePanel(); p.nameFieldStringValue = "Connections.csv"; let from = Date().addingTimeInterval(-Journal.spans[min(span, 4)].1)
        if p.runModal() == .OK, let u = p.url { do { try Data(Journal.table(all.filter { $0.at >= from }).utf8).write(to: u) } catch { NSAlert(error: error).runModal() } }
    }
}
