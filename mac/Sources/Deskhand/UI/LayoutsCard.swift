import SwiftUI

/// The keys of one action: shows them, and listens for new ones after a click.
struct KeyButton: View {
    let owner: String
    @ObservedObject var store = Store.shared
    @ObservedObject var keys = HotKeys.shared
    @ObservedObject var rec = KeyRecorder.shared
    var body: some View {
        let on = rec.owner == owner, c = HotKeys.combo(owner, store.p), name = HotKeys.name(owner, store.p)
        let twin = c.flatMap { HotKeys.twin(owner, $0, store.p) }, bad = twin != nil || keys.taken.contains(owner)
        Button { on ? rec.stop() : rec.start(owner) } label: {
            Text(on ? (rec.held.isEmpty ? "Press keys" : rec.held) : c?.label ?? "None").font(.system(size: 12, weight: .medium))
                .foregroundStyle(on ? .white : bad ? Color.stop : c == nil ? .secondary : .primary)
                .padding(.horizontal, 8).frame(minWidth: 46, minHeight: 23)
                .background(on ? Color.brandDeep : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().accessibilityLabel("Keys for \(name): \(c?.label ?? "none")")
        .help(twin.map { "“\(HotKeys.name($0, store.p))” has the same keys" } ?? (bad ? "Another app or macOS has these keys" : "Click to change"))
    }
}

/// What the recorder has to say, on the card where the keys are being changed.
struct KeyNotice: View {
    let mine: (String) -> Bool
    @ObservedObject var store = Store.shared
    @ObservedObject var rec = KeyRecorder.shared
    var body: some View {
        if let x = rec.swap, mine(x.to) {
            Notice(symbol: "keyboard", text: "\(x.combo.label) already belongs to “\(HotKeys.name(x.from, store.p))”.", tint: .warn, button: "Use it for “\(HotKeys.name(x.to, store.p))”") { rec.takeOver() }
        } else if let t = rec.trouble, let o = rec.owner, mine(o) { Notice(symbol: "keyboard", text: t, tint: .warn) }
    }
}

/// A small picture of the screen with the windows of a layout.
struct LayoutPicture: View {
    @ObservedObject var paint = Store.shared
    let layout: Layout
    var body: some View {
        let w: CGFloat = 84, h: CGFloat = 52, first = layout.places.first?.screen, here = layout.places.filter { $0.screen == first }
        ZStack(alignment: .topLeading) {
            Color.scene
            ForEach(Array(here.enumerated().reversed()), id: \.offset) { _, p in
                RoundedRectangle(cornerRadius: 3).fill(Color.card).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.brand.opacity(0.75)))
                    .overlay(Image(nsImage: p.app.icon).resizable().frame(width: 16, height: 16))
                    .frame(width: max(10, p.part.width * w - 2), height: max(10, p.part.height * h - 2)).offset(x: p.part.minX * w + 1, y: p.part.minY * h + 1)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading).clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
    }
}

struct LayoutsCard: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var side = WindowSide.shared
    @State private var gone: (layout: Layout, keys: Combo?, at: Int)?
    var body: some View {
        Card {
            if store.p.layouts.isEmpty { Text("Arrange your windows the way you like them, then save them here. One click or shortcut puts them all back.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(16); Rule() }
            KeyNotice(mine: { $0.hasPrefix(Layout.prefix) }).padding(12)
            ForEach(store.p.layouts) { l in row(l); Rule() }
            if let g = gone { Notice(symbol: "trash", text: "“\(g.layout.name)” was removed.", tint: .brand, button: "Undo") { var p = store.p; p.layouts.insert(g.layout, at: min(g.at, p.layouts.count)); p.keys[g.layout.key] = g.keys; store.p = p; gone = nil }.padding(12) }
            if let n = side.facts.layoutNote { Notice(symbol: "exclamationmark.triangle", text: n).padding(12) }
            Switch("Open apps that are closed", "When a layout needs them", $store.p.layoutsOpen)
            Rule()
            HStack { Button { side.send(.layoutSave(nil)) } label: { Label("Save the windows as they are now", systemImage: "plus") }; Spacer(); Text("On this desktop, without this window").font(.system(size: 12)).foregroundStyle(.secondary) }.padding(12)
        }
    }
    private func row(_ l: Layout) -> some View {
        HStack(spacing: 12) {
            LayoutPicture(layout: l)
            VStack(alignment: .leading, spacing: 3) {
                TextField("Name", text: Binding(get: { l.name }, set: { n in if let i = store.p.layouts.firstIndex(where: { $0.id == l.id }) { store.p.layouts[i].name = String(n.prefix(60)) } }))
                    .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).accessibilityLabel("Name of the layout")
                Text(apps(l)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            KeyButton(owner: l.key)
            Button("Use") { side.send(.layout(l.id)) }.accessibilityLabel("Use \(l.name)")
            Menu {
                Button("Save again with the windows as they are now") { side.send(.layoutSave(l.id)) }
                Button("Remove") { var p = store.p; gone = (l, p.keys[l.key], p.layouts.firstIndex { $0.id == l.id } ?? 0); p.layouts.removeAll { $0.id == l.id }; p.keys[l.key] = nil; store.p = p }
            } label: { Image(systemName: "ellipsis") }.menuStyle(.button).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(l.name)")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
    private func apps(_ l: Layout) -> String { var s = Set<String>(); return l.places.filter { s.insert($0.app.id).inserted }.map(\.app.name).joined(separator: ", ") }
}

/// Looks for a new version, only when asked.
struct UpdateCard: View {
    @ObservedObject var up = Updater.shared
    var body: some View {
        Card {
            switch up.step {
            case .idle: line("Updates", "Deskhand only looks when you click") { Button("Check for updates") { up.look() } }
            case .looking: line("Looking for a new version…", nil) { ProgressView().controlSize(.small) }
            case .newest: line("You have the newest version", "Deskhand \(Updater.version)") { Button("Check again") { up.look() } }
            case .found(let r): line("Deskhand \(r.version) is ready", "You have \(Updater.version). The download is \(ByteCountFormatter.string(fromByteCount: Int64(r.size), countStyle: .file))") { SwiftUI.Link("What's new", destination: r.page); Button("Update now") { up.get(r) }.buttonStyle(.borderedProminent).tint(.brandDeep) }
            case .loading(let r, let f): line("Downloading Deskhand \(r.version)…", nil) { ProgressView(value: min(f, 1)).frame(width: 180).tint(.brand) }
            case .placing(let r): line("Installing Deskhand \(r.version)…", "Deskhand closes and opens again by itself") { ProgressView().controlSize(.small) }
            case .failed(let t, let r): line("That didn't work", t) { if let r { SwiftUI.Link("Open the download page", destination: r.page) }; Button("Try again") { if let r, Updater.rule != nil { up.get(r) } else { up.look() } } }
            }
        }
    }
    private func line<V: View>(_ t: String, _ n: String?, @ViewBuilder _ v: @escaping () -> V) -> some View { Row(title: t, note: n) { HStack(spacing: 10) { v() } } }
}
