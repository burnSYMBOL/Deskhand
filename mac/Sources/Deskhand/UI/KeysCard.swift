import Carbon
import SwiftUI

/// Every shortcut, each with its own keys to click and change.
struct KeysCard: View {
    @Binding var over: Spot?
    @ObservedObject var store = Store.shared
    @ObservedObject var rec = KeyRecorder.shared
    private var changed: Bool { store.p.keys.keys.contains { !$0.hasPrefix(Layout.prefix) } || store.p.lead != HotKeys.firstLead }

    var body: some View {
        Card {
            Switch("Keyboard shortcuts", "Click the keys of an action, then press new ones", $store.p.hotkeysOn)
            VStack(alignment: .leading, spacing: 10) {
                KeyNotice(mine: { !$0.hasPrefix(Layout.prefix) })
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
                Button("Reset all shortcuts") { rec.leave(); var p = store.p; p.keys = p.keys.filter { $0.key.hasPrefix(Layout.prefix) }; p.lead = HotKeys.firstLead; store.p = p }.controlSize(.small).disabled(!changed)
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .onDisappear { rec.leave() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in rec.stop() }
    }

    private func row(_ s: Spot) -> some View {
        let on = rec.owner == s.rawValue, own = store.p.keys[s.rawValue] != nil
        return HStack(spacing: 10) {
            SpotIcon(spot: s)
            Text(s.label).font(.system(size: 12.5)).lineLimit(1)
            Spacer(minLength: 4)
            if own, !on {
                Button { rec.leave(); store.p.keys[s.rawValue] = nil } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 18, height: 22).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Back to the original keys").accessibilityLabel("Reset \(s.label)")
            }
            KeyButton(owner: s.rawValue)
        }
        .padding(.leading, 9).padding(.trailing, 5).frame(height: 32)
        .background(over == s ? Color.brand.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle()).onHover { over = $0 ? s : (over == s ? nil : over) }
    }
}
