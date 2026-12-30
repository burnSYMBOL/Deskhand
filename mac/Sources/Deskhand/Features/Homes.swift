import AppKit
import SwiftUI

/// An app that always opens in the same place.
struct Home: Codable, Equatable, Identifiable {
    var app: AppRef, spot = Spot.left
    var id: String { app.id }
    static let spots: [Spot] = Spot.allCases.filter { $0.part != nil } + [.center]
}

/// Puts the first window of a listed app in its place. Only listens to the apps on the list, and does nothing at all while the list is empty.
final class Homes {
    static let shared = Homes()
    private var watched: [pid_t: AXObserver] = [:], seen = Set<pid_t>(), had: [Home]?
    private let queue = DispatchQueue(label: "homes", qos: .userInitiated)
    private var list: [Home] { let p = Store.shared.now; return p.snapOn ? p.homes : [] }
    private func home(_ a: NSRunningApplication) -> Home? { list.first { $0.app.matches(id: a.bundleIdentifier, path: a.bundleURL?.path) } }

    /// On the main thread: an app was opened or quit, or the list changed.
    func apps() {
        let l = list, first = had == nil || had! != l; had = l
        if l.isEmpty, watched.isEmpty { seen = []; return }
        let open = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && home($0) != nil }, ids = Set(open.map(\.processIdentifier))
        for (pid, o) in watched where !ids.contains(pid) { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes); watched[pid] = nil }
        seen.formIntersection(ids)
        for a in open where seen.insert(a.processIdentifier).inserted { let pid = a.processIdentifier; queue.async { self.placed[pid] = first ? 0 : nil }; attach(a, fresh: !first, tries: 0) } // one that was open already stays where it is
    }
    /// An app can't be listened to until it has started, so try for a while.
    private func attach(_ a: NSRunningApplication, fresh: Bool, tries: Int) {
        let pid = a.processIdentifier; guard AX.trusted, watched[pid] == nil, seen.contains(pid), !a.isTerminated else { return }
        var o: AXObserver?; AXObserverCreate(pid, { _, el, _, _ in Homes.shared.opened(AX(el).pid) }, &o)
        if let o, AXObserverAddNotification(o, AXUIElementCreateApplication(pid), kAXWindowCreatedNotification as CFString, nil) == .success {
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes); watched[pid] = o; if fresh { opened(pid) }
        } else if tries < 60 { DispatchQueue.main.asyncAfter(deadline: .now() + (tries < 20 ? 0.1 : 0.5)) { self.attach(a, fresh: fresh, tries: tries + 1) } }
    }
    private var placed: [pid_t: CGWindowID] = [:] // on the queue
    private func opened(_ pid: pid_t) {
        guard let a = NSRunningApplication(processIdentifier: pid), let h = home(a) else { return }
        queue.asyncAfter(deadline: .now() + 0.05) { [self] in
            // The first window of an app that was just opened, or the only one later. A second one goes where the app wants it.
            let all = AX(pid: pid).windows.filter { $0.subrole == "AXStandardWindow" }; guard all.count == 1 || placed[pid] == nil, let w = all.count == 1 ? all[0] : AX(pid: pid).child("AXMainWindow") ?? all.first, w.windowID != 0, placed[pid] != w.windowID else { return }
            placed[pid] = w.windowID; if placed.count > 200 { placed = [pid: w.windowID] }
            let got = Snapper.shared.queue.sync { Snapper.shared.place(w, h.spot) }
            // Many apps put their window where they had it a moment after it shows.
            queue.asyncAfter(deadline: .now() + 0.6) { if let got, let f = w.frame, abs(f.minX - got.minX) + abs(f.minY - got.minY) + abs(f.width - got.width) + abs(f.height - got.height) > 6, NSEvent.pressedMouseButtons == 0 { _ = Snapper.shared.queue.sync { Snapper.shared.place(w, h.spot) } } }
            DispatchQueue.main.async { SeamDrag.shared.changed() }
        }
    }
}

struct HomesCard: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Card {
            if store.p.homes.isEmpty { Text("Add an app and pick a place, such as Notes on the right half. Its first window goes there each time it opens.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(16) }
            ForEach(store.p.homes) { h in
                HStack(spacing: 11) {
                    Image(nsImage: h.app.icon).resizable().frame(width: 28, height: 28).opacity(h.app.isInstalled ? 1 : 0.4)
                    Text(h.app.name).font(.system(size: 13)).lineLimit(1)
                    Spacer()
                    Picker("Where \(h.app.name) opens", selection: Binding(get: { h.spot }, set: { s in if let i = store.p.homes.firstIndex(where: { $0.id == h.id }) { store.p.homes[i].spot = s } })) { ForEach(Home.spots) { Text($0.label).tag($0) } }.labelsHidden().fixedSize()
                    Button { store.p.homes.removeAll { $0.id == h.id } } label: { Image(systemName: "minus.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Remove \(h.app.name)").accessibilityLabel("Remove \(h.app.name)")
                }.padding(.horizontal, 14).padding(.vertical, 7)
                Rule()
            }
            HStack { AddApp { a in if !store.p.homes.contains(where: { $0.id == a.id }) { store.p.homes.append(Home(app: a)) } }; Spacer() }.padding(12)
        }
    }
}
