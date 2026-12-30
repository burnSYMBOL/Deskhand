import SwiftUI

/// The real bar, over a line of made-up selected text.
struct BarPreview: View {
    @ObservedObject var store = Store.shared
    @StateObject private var state = BarState()
    var body: some View {
        VStack(spacing: -8) {
            BarView(buttons: store.p.barButtons.filter { $0.on && $0.kind != .link }, words: store.p.barSpell ? ["harbor", "harbour"] : [], state: state) { _ in }.allowsHitTesting(false)
            HStack(spacing: 0) {
                Text("Meet at the old "); Text("harbur").background(Color.brand.opacity(0.35)); Text(" market at noon.")
            }.font(.system(size: 16, design: .serif))
        }
    }
}

struct TextPage: View {
    @ObservedObject var store = Store.shared
    @State private var editing: BarButton?
    var body: some View {
        FeaturePage(page: .text) {
            ZStack { Color.scene; BarPreview() }.frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack { SectionTitle("Buttons"); Spacer(); Button { editing = BarButton(kind: .url, name: "", symbol: "star", value: "", custom: true) } label: { Label("New button", systemImage: "plus") } }
            Card {
                ForEach($store.p.barButtons) { $b in
                    if b.id != store.p.barButtons.first?.id { Rule() }
                    HStack(spacing: 12) {
                        Image(systemName: b.symbol).font(.system(size: 13, weight: .medium)).frame(width: 22).foregroundStyle(b.on ? Color.brand : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.name).font(.system(size: 13))
                            if let n = Self.note(b) { Text(n).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                        }
                        Spacer()
                        if b.kind == .url || b.kind == .shortcut { Button("Edit") { editing = b }.controlSize(.small) }
                        HStack(spacing: 2) { arrow("chevron.up", b, -1); arrow("chevron.down", b, 1) }
                        Toggle(b.name, isOn: $b.on).labelsHidden().toggleStyle(.switch).tint(.brand).controlSize(.small)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                }
            }
            Card {
                Switch("Suggest spellings", "Select one misspelled word to see better ones, then click to swap it in. Works offline, and nothing you select leaves this Mac.", $store.p.barSpell)
                Rule()
                Switch("Also show it when I select with the keyboard", nil, $store.p.barKeyboard)
            }
            SectionTitle("Never show it in")
            AppList(apps: $store.p.barSkips, empty: "It shows in every app. Password fields are always skipped.")
        }
        .sheet(item: $editing) { b in ButtonEditor(b: b) }
    }
    static func note(_ b: BarButton) -> String? {
        switch b.kind {
        case .link: "Only when the selection is a web address"
        case .cut, .paste, .upper, .lower, .title: "Only where you can type"
        case .url: b.value
        case .shortcut: "Runs the shortcut “\(b.value)”"
        default: nil
        }
    }
    func arrow(_ s: String, _ b: BarButton, _ by: Int) -> some View {
        let i = store.p.barButtons.firstIndex { $0.id == b.id } ?? 0, ok = store.p.barButtons.indices.contains(i + by)
        return Button { store.p.barButtons.swapAt(i, i + by) } label: { Image(systemName: s).font(.system(size: 10, weight: .bold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).opacity(ok ? 1 : 0.25).disabled(!ok).accessibilityLabel("Move \(b.name) \(by < 0 ? "up" : "down")")
    }
}

struct ButtonEditor: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    @State var b: BarButton
    @Environment(\.dismiss) private var dismiss
    private let symbols = ["star", "magnifyingglass", "globe", "cart", "play.rectangle", "map", "book", "character.bubble", "envelope", "bubble.left", "music.note", "film", "newspaper", "graduationcap", "hammer", "wand.and.stars", "checklist", "note.text"]
    private var exists: Bool { Store.shared.p.barButtons.contains { $0.id == b.id } }
    private var good: Bool {
        !b.name.trimmingCharacters(in: .whitespaces).isEmpty && !b.value.trimmingCharacters(in: .whitespaces).isEmpty && (b.kind == .shortcut || TextBar.address(b.value, "test") != nil)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(exists ? "Edit button" : "New button").font(.system(size: 17, weight: .bold))
            if b.custom {
                Picker("What it does", selection: $b.kind) { Text("Opens a web page").tag(BarButton.Kind.url); Text("Runs a shortcut").tag(BarButton.Kind.shortcut) }.pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 5) { Text("Name").font(.system(size: 12, weight: .medium)); TextField("Name", text: $b.name, prompt: Text("YouTube")).labelsHidden() }
            VStack(alignment: .leading, spacing: 5) {
                Text(b.kind == .url ? "Web address" : "Name of the shortcut").font(.system(size: 12, weight: .medium))
                TextField("Value", text: $b.value, prompt: Text(b.kind == .url ? "https://www.youtube.com/results?search_query={text}" : "Save to Notes")).labelsHidden()
                Text(b.kind == .url ? "{text} is replaced by what you selected." : "The selected text is handed to it as input.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 6), count: 9), spacing: 6) {
                ForEach(symbols, id: \.self) { s in
                    Button { b.symbol = s } label: {
                        Image(systemName: s).font(.system(size: 15)).frame(width: 40, height: 34)
                            .foregroundStyle(b.symbol == s ? .white : .primary).background(b.symbol == s ? Color.brandDeep : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).accessibilityLabel("Icon \(s)")
                }
            }
            HStack {
                if exists, b.custom { Button("Delete", role: .destructive) { Store.shared.p.barButtons.removeAll { $0.id == b.id }; dismiss() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(exists ? "Save" : "Add button") {
                    if let i = Store.shared.p.barButtons.firstIndex(where: { $0.id == b.id }) { Store.shared.p.barButtons[i] = b } else { Store.shared.p.barButtons.append(b) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!good)
            }
        }
        .textFieldStyle(.roundedBorder).padding(22).frame(width: 460)
    }
}
