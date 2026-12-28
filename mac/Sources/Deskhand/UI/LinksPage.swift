import SwiftUI

/// The list of every connection on this Mac, under the Internet page.
struct LinkTable: View {
    @ObservedObject var store = Store.shared
    let links: [Link]
    let flip: (AppRef) -> Void
    let custom: (AppRef) -> Void
    @State private var find = ""
    @State private var picked: Link.ID?
    @State private var order = [KeyPathComparator(\Link.app.name, comparator: .localizedStandard)]
    @AppStorage("linksWaiting", store: Store.defaults) private var waiting = false

    private var rows: [Link] {
        let f = find.trimmingCharacters(in: .whitespaces)
        return links.filter { l in
            (waiting || l.state != .waiting) && (f.isEmpty || [l.app.name, l.part, l.where_, l.address, l.portText, l.proto, l.stateText].contains { $0.localizedCaseInsensitiveContains(f) })
        }.sorted(using: order + [KeyPathComparator(\Link.app.name, comparator: .localizedStandard), KeyPathComparator(\Link.address), KeyPathComparator(\Link.id)])
    }
    private func isBlocked(_ a: AppRef) -> Bool { store.p.isCut(a) }

    var body: some View {
        let shown = rows
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
                    TextField("Find an app, address or port", text: $find).textFieldStyle(.plain).font(.system(size: 13))
                }
                Text("\(shown.count) \(shown.count == 1 ? "connection" : "connections")").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                Toggle("Names", isOn: $store.p.netNames).help("Asks your name server which name belongs to each address")
                Toggle("Waiting ports", isOn: $waiting).help("Also shows ports that apps keep open for others to connect to")
            }
            .toggleStyle(.checkbox).font(.system(size: 12.5)).padding(.horizontal, 14).frame(height: 42)
            Color.line.frame(height: 1)
            Table(shown, selection: $picked, sortOrder: $order) {
                TableColumn("App", value: \.app.name) { l in
                    HStack(spacing: 8) {
                        Image(nsImage: l.app.icon).resizable().frame(width: 18, height: 18).saturation(l.state == .stopped ? 0.1 : 1)
                        Text(l.app.name).lineLimit(1).help(l.part.isEmpty ? l.app.path : "\(l.part) for \(l.app.name)")
                    }.opacity(l.state == .closed ? 0.5 : 1)
                }.width(min: 100, ideal: 125)
                TableColumn("Connected to", value: \.where_) { l in
                    Text(l.address == "*" ? "Anyone" : l.where_).lineLimit(1).truncationMode(.middle).help("\(l.address), from \(l.local)").opacity(l.state == .closed ? 0.5 : 1)
                }.width(min: 120, ideal: 158)
                TableColumn("Port", value: \.port) { l in Text(l.address == "*" ? Self.localPort(l.local) : l.portText).lineLimit(1).monospacedDigit().foregroundStyle(.secondary) }.width(min: 50, ideal: 78)
                TableColumn("Type", value: \.proto) { l in Text(l.proto).foregroundStyle(.secondary) }.width(min: 38, ideal: 40, max: 60)
                TableColumn("State", value: \.state.rawValue) { l in
                    HStack(spacing: 6) { Circle().fill(Self.tint(l.state)).frame(width: 7, height: 7); Text(l.stateText).lineLimit(1).foregroundStyle(l.state == .stopped ? Color.stop : .primary) }
                }.width(min: 66, ideal: 82)
                TableColumn("Speed", value: \.rate) { l in
                    Text(l.rate < 1 ? "" : Traffic.rate(l.rate)).monospacedDigit().foregroundStyle(Color.brand).help("↓ \(Traffic.rate(l.down))  ↑ \(Traffic.rate(l.up))")
                }.width(min: 60, ideal: 64)
                TableColumn("") { l in
                    if l.mine { let off = isBlocked(l.app); Button(off ? "Let back on" : "Cut off") { flip(l.app) }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(off ? Color.brand : .stop).accessibilityLabel(off ? "Let \(l.app.name) back on" : "Cut off \(l.app.name)") }
                    else { Text("System").font(.system(size: 11)).foregroundStyle(.tertiary).help("Runs as part of macOS, so Deskhand can't cut it off") }
                }.width(min: 70, ideal: 74, max: 84)
            }
            .contextMenu(forSelectionType: Link.ID.self) { ids in
                if let l = links.first(where: { ids.contains($0.id) }) {
                    Button("Copy address") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(l.address, forType: .string) }
                    if l.mine { Button(isBlocked(l.app) ? "Let \(l.app.name) back on" : "Cut off \(l.app.name)") { flip(l.app) } }
                    if store.p.blocked.contains(where: { $0.id == l.app.id }) { Menu("Let it online for a while") { PassItems(app: l.app, custom: custom) } }
                }
            }
            .font(.system(size: 12)).tableStyle(.inset(alternatesRowBackgrounds: true)).scrollContentBackground(.hidden)
            .overlay { if shown.isEmpty { Text(find.isEmpty ? "Connections appear here as soon as there are any." : "Nothing matches “\(find)”.").font(.system(size: 12.5)).foregroundStyle(.secondary) } }
        }
        .background(Color.card).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line))
    }
    static func localPort(_ s: String) -> String { s.lastIndex { $0 == ":" || $0 == "." }.map { String(s[s.index(after: $0)...]) } ?? "" }
    static func tint(_ s: Link.State) -> Color {
        switch s { case .stopped: .stop; case .open: .brand; case .starting, .ending: .warn; case .waiting, .closed: .secondary.opacity(0.5) }
    }
}
