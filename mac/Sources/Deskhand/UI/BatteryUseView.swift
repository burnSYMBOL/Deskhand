import SwiftUI

/// What uses power at this moment. Reads macOS' counters every 3 seconds, only while the page shows it.
final class UseNow: ObservableObject {
    static let shared = UseNow()
    struct Live: Identifiable { let app: AppRef, watts: Double; var id: String { app.id } }
    @Published var now: [Live]?
    var fake: [BatteryUse.Share]?
    private var timer: Timer?, last: (at: UInt64, counts: [pid_t: BatteryUse.Count])?
    func start() { guard timer == nil, !Shots.on else { return }; last = nil; look(); timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.look() }; timer?.tolerance = 0.5; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if self?.timer != nil { self?.look() } } }
    func stop() { timer?.invalidate(); timer = nil; last = nil; now = nil }
    private func look() {
        let c = BatteryUse.counts(), t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), clock = mach_absolute_time(); defer { last = (clock, c); at = t }
        guard let last, t > at else { return }; var apps: [String: (AppRef, Double)] = [:]; let s = Double(t - at) / 1e9
        for (pid, j) in BatteryUse.between(last.counts, c, since: last.at) where j / s > 0.005 { if let o = BatteryUse.owner(pid) { apps[o.id, default: (o, 0)].1 += j / s } }
        now = apps.values.map { Live(app: $0.0, watts: $0.1) }.sorted { $0.watts > $1.watts }
    }
    private var at: UInt64 = 0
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
        if let f = live.fake { return (total: 48, seconds: 12_600, apps: f) }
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
                let l = live.fake.map { $0.map { UseNow.Live(app: $0.app, watts: $0.percent / 5) } } ?? live.now
                if let l { let top = max(l.first?.watts ?? 1, 0.5); ForEach(l.prefix(8)) { row($0.app, $0.watts / top, String(format: "%.2f W", $0.watts)) }; if l.isEmpty { quiet("Nothing is using much right now.") } } else { quiet("Measuring…") }
            } else if !store.p.batteryUse { quiet("Off. Once you turn it on, it shows what uses the battery from then on.") }
            else if s.total <= 0 { quiet("Nothing recorded yet. Deskhand notes it while the Mac runs on its battery.") }
            else {
                HStack { Text("\(BatteryUse.text(s.total)) of a full battery"); Spacer(); Text(BatteryIcon.time(Int(s.seconds / 60)) + " on battery") }.font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
                let rest = max(0, s.total - s.apps.reduce(0) { $0 + $1.percent }), top = max(s.apps.first?.percent ?? 0, rest, 0.1)
                ForEach(s.apps.prefix(10)) { row($0.app, $0.percent / top, BatteryUse.text($0.percent)) }
                row(nil, rest / top, BatteryUse.text(rest))
            }
            Rule()
            Switch("Keep track of battery use", "Off by default. Kept only on this Mac, for 30 days", $store.p.batteryUse)
        }
        .onAppear { load(); if span == 0 { live.start() } }.onDisappear { live.stop() }
        .onChange(of: span) { _, n in n == 0 ? live.start() : live.stop(); load() }.onChange(of: watch.info) { load() }
        .confirmationDialog("Clear what was recorded about battery use?", isPresented: $sure) { Button("Clear", role: .destructive) { WindowSide.shared.send(.clearUse); all = [] } } message: { Text("This can't be undone.") }
    }
    private func load() { guard !Shots.on else { return }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { all = BatteryUse.load() } } // the main program writes it first
    private func quiet(_ t: String) -> some View { Text(t).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 22) }
    private func row(_ a: AppRef?, _ part: Double, _ value: String) -> some View {
        HStack(spacing: 11) {
            Group { if let a { Image(nsImage: a.icon).resizable() } else { Image(systemName: "laptopcomputer").font(.system(size: 15)).foregroundStyle(.secondary) } }.frame(width: 24, height: 24)
            Text(a?.name ?? "Screen, macOS and the rest").font(.system(size: 13)).lineLimit(1).frame(width: 200, alignment: .leading)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.line.opacity(0.6)); Capsule().fill(a == nil ? Color.secondary.opacity(0.5) : Color.brand).frame(width: max(4, g.size.width * min(1, part))) } }.frame(height: 6)
            Text(value).font(.system(size: 12.5, weight: .medium)).monospacedDigit().frame(width: 74, alignment: .trailing)
        }.padding(.horizontal, 16).padding(.vertical, 5).help(a?.path ?? "The screen, Wi-Fi, parts of macOS, and programs that ended before they could be read").accessibilityElement(children: .combine)
    }
}
