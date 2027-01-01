import CPriv
import SwiftUI

/// What uses power at this moment. Reads macOS' counters every 3 seconds, only while the page shows it.
final class UseNow: ObservableObject {
    static let shared = UseNow()
    /// percent is in watts here.
    @Published var now: (watts: Double, list: [BatteryUse.Share])?
    var fake: [BatteryUse.Share]?
    private var timer: Timer?, last: (at: UInt64, counts: [UInt64: BatteryUse.Count], chip: BatteryUse.Chip)?
    func start() { guard timer == nil, !Shots.on else { return }; last = nil; look(); timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.look() }; timer?.tolerance = 0.5; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if self?.timer != nil { self?.look() } } }
    func stop() { timer?.invalidate(); timer = nil; last = nil; now = nil }
    private func look() {
        let c = BatteryUse.counts(), chip = BatteryUse.chip(), t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); defer { last = (t, last?.counts.merging(c) { $1 } ?? c, chip) }
        guard let last, t > last.at else { return }; let s = Double(t - last.at) / 1e9, all = max(0, dh_watts("PSTR"))
        // As if a full battery held 100 joules for each second: then a percent is a watt.
        let d = BatteryUse.drains(last.counts, c, rest: BatteryUse.rest(last.chip, chip, screen: max(0, dh_watts("PDBR")) * s, asleep: 0), real: all * s, percent: all, full: 100 * s, seconds: s, at: Date(), fresh: true, owner: BatteryUse.owner)
        let r = BatteryUse.shares(d, span: 0); now = (r.total, r.apps)
    }
}

/// The list on the page "Battery".
struct BatteryUseCard: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var watch = BatteryWatch.shared
    @ObservedObject var live = UseNow.shared
    @State var span = 1 // 0 is right now
    @State private var all: [Drain] = []
    @State private var sure = false
    private var sums: (total: Double, seconds: Double, apps: [BatteryUse.Share]) {
        if let f = live.fake { return (total: f.reduce(0) { $0 + $1.percent }, seconds: 12_600, apps: f) }
        return span > 0 ? BatteryUse.shares(all, span: span - 1) : (total: 0, seconds: 0, apps: [])
    }
    var body: some View {
        let s = sums
        Card {
            HStack(spacing: 12) {
                Text("What used the battery").font(.system(size: 13.5, weight: .medium)); Spacer()
                Picker("Time", selection: $span) { Text("Right now").tag(0); ForEach(BatteryUse.spans.indices, id: \.self) { Text(BatteryUse.spans[$0].0).tag($0 + 1) } }.labelsHidden().fixedSize()
                Menu { Button("Clear what was recorded…") { sure = true }.disabled(all.isEmpty); Button("Battery in System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!) } } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for battery use")
            }.padding(.horizontal, 16).padding(.vertical, 10)
            Rule()
            if span == 0 {
                if let l = live.fake.map({ (watts: $0.reduce(0) { $0 + $1.percent } / 3, list: $0.map { var x = $0; x = .init(app: x.app, percent: x.percent / 3, part: x.part, note: x.note); return x }) }) ?? live.now {
                    sum(String(format: "%.1f W in all", l.watts), "")
                    let top = max(l.list.first?.percent ?? 1, 0.5); ForEach(l.list.filter { $0.percent >= 0.01 }.prefix(12)) { row($0, $0.percent / top, String(format: "%.2f W", $0.percent)) }
                } else { quiet("Measuring…") }
            } else if !store.p.batteryUse { quiet("Off. Once you turn it on, it shows what uses the battery from then on.") }
            else if s.total <= 0 { quiet("Nothing recorded yet. Deskhand notes it while the Mac runs on its battery.") }
            else {
                sum("\(BatteryUse.text(s.total)) of a full battery", BatteryIcon.time(Int(s.seconds / 60)) + " on battery")
                let top = max(s.apps.first?.percent ?? 0, 0.1)
                ForEach(s.apps.prefix(14)) { row($0, $0.percent / top, BatteryUse.text($0.percent)) }
                if s.apps.count > 14 { row(.init(app: AppRef(name: "Everything else", path: "", bundleID: ""), percent: 0, part: .small), s.apps.dropFirst(14).reduce(0) { $0 + $1.percent } / top, BatteryUse.text(s.apps.dropFirst(14).reduce(0) { $0 + $1.percent })) }
            }
            Rule()
            Switch("Keep track of battery use", "Off by default. Kept only on this Mac, for 30 days", $store.p.batteryUse)
            Rule()
            Switch("Tell me when an app uses a lot", "A note when one suddenly takes far more than it usually does", $store.p.hogOn).disabled(!store.p.batteryUse)
        }
        .onAppear { load(); if span == 0 { live.start() } }.onDisappear { live.stop() }
        .onChange(of: span) { _, n in n == 0 ? live.start() : live.stop(); load() }.onChange(of: watch.info) { load() }
        .confirmationDialog("Clear what was recorded about battery use?", isPresented: $sure) { Button("Clear", role: .destructive) { WindowSide.shared.send(.clearUse); all = [] } } message: { Text("This can't be undone.") }
    }
    private func load() { guard !Shots.on else { return }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { all = BatteryUse.load() } } // the main program writes it first
    private func quiet(_ t: String) -> some View { Text(t).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 22) }
    private func sum(_ a: String, _ b: String) -> some View { HStack { Text(a); Spacer(); Text(b) }.font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4) }
    private func row(_ a: BatteryUse.Share, _ part: Double, _ value: String) -> some View {
        HStack(spacing: 11) {
            Group { if let p = a.part { Image(systemName: p.symbol).font(.system(size: 14)).foregroundStyle(.secondary) } else { Image(nsImage: a.app.icon).resizable() } }.frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) { Text(a.name).font(.system(size: 13)).lineLimit(1); if !a.note.isEmpty { Text(a.note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) } }.frame(width: 210, alignment: .leading)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.line.opacity(0.6)); Capsule().fill(a.part == nil ? Color.brand : Color.secondary.opacity(0.5)).frame(width: max(4, g.size.width * min(1, part))) } }.frame(height: 6)
            Text(value).font(.system(size: 12.5, weight: .medium)).monospacedDigit().frame(width: 78, alignment: .trailing)
        }.padding(.horizontal, 16).padding(.vertical, 5).help(a.part?.help ?? "\(a.app.path)\nIncludes everything it started, also what has ended since").accessibilityElement(children: .combine)
    }
}
