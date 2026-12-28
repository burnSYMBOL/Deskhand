import SwiftUI

/// Ways to let a blocked app online for a while. Goes inside any menu.
struct PassItems: View {
    let app: AppRef
    let custom: (AppRef) -> Void
    @ObservedObject var store = Store.shared
    var body: some View {
        if store.p.pass(app.id) != nil { Button("Block again now") { store.p.block(app) }; Divider() }
        Section("Let \(app.name) online") {
            Button("For 15 minutes") { give(.minutes, 15) }
            Button("For 1 hour") { give(.minutes, 60) }
            if app.path.hasSuffix(".app") { Button("The next time it's open") { give(.opens, 1) } }
            if Reports.allowed { Button("For 10 connections") { give(.links, 10) } }
            Button("Choose how much…") { custom(app) }
        }
        Divider()
        Button("Always let it online") { store.p.free(app) }
    }
    private func give(_ k: Pass.Kind, _ n: Int) { store.p.let_(.make(app.id, k, n)) }
}

struct PassEditor: View {
    let app: AppRef
    @Environment(\.dismiss) private var dismiss
    @State var kind = Pass.Kind.minutes
    @State var number = 30
    private var kinds: [Pass.Kind] { Pass.Kind.allCases.filter { $0 == .minutes || $0 == .opens && app.path.hasSuffix(".app") || $0 == .links && Reports.allowed } }
    static func name(_ k: Pass.Kind) -> String { switch k { case .minutes: "Minutes"; case .opens: "Opens"; case .links: "Connections" } }
    private var note: String {
        switch kind {
        case .minutes: "Blocked again when the time is up, also if you close Deskhand."
        case .opens: "Counts each time you open the app. If it's open now, that's the first. Blocked again when it quits after the last one."
        case .links: "One page or download can use several. The first one over the limit ends them all."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 11) { Image(nsImage: app.icon).resizable().frame(width: 32, height: 32); Text("Let \(app.name) online for").font(.system(size: 15, weight: .semibold)).lineLimit(1) }
            Picker("Count", selection: $kind) { ForEach(kinds) { Text(Self.name($0)).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 8) {
                TextField("How many", value: $number, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 84)
                Stepper("How many", value: $number, in: 1...9999).labelsHidden()
                Text(Self.name(kind).lowercased()).foregroundStyle(.secondary)
            }
            Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(minHeight: 46, alignment: .top)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Let it online") { Store.shared.p.let_(.make(app.id, kind, number)); dismiss() }.buttonStyle(.borderedProminent).tint(.brandDeep).keyboardShortcut(.defaultAction).disabled(!(1...9999).contains(number))
            }
        }
        .padding(22).frame(width: 400)
        .onChange(of: kind) { _, k in number = k == .minutes ? 30 : k == .opens ? 3 : 25 }
    }
}
