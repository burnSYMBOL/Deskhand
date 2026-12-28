import Carbon
import SwiftUI

/// Every shortcut, each with its own keys to click and change.
struct KeysCard: View {
    @Binding var over: Spot?
    @ObservedObject var store = Store.shared
    @ObservedObject var keys = HotKeys.shared
    @ObservedObject var rec = KeyRecorder.shared
    private var changed: Bool { !store.p.keys.isEmpty || store.p.lead != HotKeys.firstLead }

    var body: some View {
        Card {
            Switch("Keyboard shortcuts", "Click the keys of an action, then press new ones", $store.p.hotkeysOn)
            VStack(alignment: .leading, spacing: 10) {
                if let x = rec.swap {
                    Notice(symbol: "keyboard", text: "\(x.combo.label) already belongs to “\(x.from.label)”.", tint: .warn, button: "Use it for “\(x.to.label)”") { rec.takeOver() }
                } else if let t = rec.trouble { Notice(symbol: "keyboard", text: t, tint: .warn) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 236), spacing: 6)], spacing: 4) { ForEach(HotKeys.all, id: \.spot) { row($0.spot) } }
            }
            .padding(.horizontal, 8).padding(.bottom, 10)
            Rule()
            Row(title: "Start every shortcut with", note: "Two or three keys. Shortcuts you changed yourself stay as they are") {
                HStack(spacing: 5) {
                    ForEach(Combo.order, id: \.mask) { k in
                        let on = store.p.lead & k.mask != 0, next = store.p.lead ^ k.mask
                        Button { if HotKeys.goodLead(next) { rec.leave(); store.p.lead = next } } label: {
                            Text(k.sign).font(.system(size: 14, weight: .medium)).frame(width: 32, height: 26).foregroundStyle(on ? .white : .primary)
                                .background(on ? Color.brandDeep : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(HotKeys.goodLead(next) ? k.name : on ? "At least two keys are needed: add another one first" : "Three keys at most").accessibilityLabel(k.name).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            Rule()
            HStack {
                Text("While choosing: ⌫ removes the keys, esc keeps the old ones").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button("Reset all shortcuts") { rec.leave(); var p = store.p; p.keys = [:]; p.lead = HotKeys.firstLead; store.p = p }.controlSize(.small).disabled(!changed)
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .onDisappear { rec.leave() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in rec.stop() }
    }

    private func row(_ s: Spot) -> some View {
        let on = rec.spot == s, c = HotKeys.combo(s, store.p), own = store.p.keys[s.rawValue] != nil
        let twin = c.flatMap { HotKeys.twin(s, $0, store.p) }, bad = twin != nil || keys.taken.contains(s)
        return HStack(spacing: 10) {
            SpotIcon(spot: s)
            Text(s.label).font(.system(size: 12.5)).lineLimit(1)
            Spacer(minLength: 4)
            if own, !on {
                Button { rec.leave(); store.p.keys[s.rawValue] = nil } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 18, height: 22).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Back to the original keys").accessibilityLabel("Reset \(s.label)")
            }
            Button { on ? rec.stop() : rec.start(s) } label: {
                Text(on ? (rec.held.isEmpty ? "Press keys" : rec.held) : c?.label ?? "None").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(on ? .white : bad ? Color.stop : c == nil ? .secondary : .primary)
                    .padding(.horizontal, 8).frame(minWidth: 46, minHeight: 23)
                    .background(on ? Color.brandDeep : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).fixedSize().accessibilityLabel("Keys for \(s.label): \(c?.label ?? "none")")
            .help(twin.map { "“\($0.label)” has the same keys" } ?? (bad ? "Another app or macOS has these keys" : "Click to change"))
        }
        .padding(.leading, 9).padding(.trailing, 5).frame(height: 32)
        .background(over == s ? Color.brand.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle()).onHover { over = $0 ? s : (over == s ? nil : over) }
    }
}
