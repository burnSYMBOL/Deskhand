import AppKit
import CoreServices
import SwiftUI

/// Tells when a program sets itself up to start by itself. macOS says when something changes in the three folders where that happens, so nothing is looked at in between.
final class StartNews {
    static let shared = StartNews()
    struct Item: Identifiable, Equatable { let job: Launch.Job; var maker: Maker?; var trouble: String?, busy = false; var id: String { job.id } }
    private let queue = DispatchQueue(label: "start", qos: .utility)
    private var stream: FSEventStreamRef?
    static let folders = [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]

    /// What makes an entry a new one. Numbers don't count, or every update of an app with its version in the path would be news.
    static func key(_ j: Launch.Job) -> String { (j.plist.path + "|" + j.program + (j.atStart ? "" : "|when needed")).replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression) }
    /// Only Deskhand's own parts, by where they really are: anybody can take a name.
    static func ours(_ j: Launch.Job) -> Bool { j.program == Charge.helper || Firewall.matches(j.program, Bundle.main.bundlePath) }
    static func fresh(_ l: [Launch.Job], known: Set<String>) -> [Launch.Job] { l.filter { !known.contains(key($0)) && $0.atStart && !ours($0) } }

    func update() {
        guard Store.shared.now.startNews else {
            if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }; stream = nil
            queue.async { Store.defaults.removeObject(forKey: "startKnown") }; Ask.shared.starts([]); return
        }
        guard stream == nil else { return }
        var c = FSEventStreamContext()
        guard let s = FSEventStreamCreate(nil, { _, _, _, _, _, _ in StartNews.shared.look() }, &c, Self.folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.5, UInt32(kFSEventStreamCreateFlagFileEvents)) else { return }
        FSEventStreamSetDispatchQueue(s, queue); FSEventStreamStart(s); stream = s
        queue.async { self.look() } // also what came while Deskhand was closed
    }
    /// On the queue. The first time everything counts as known.
    private func look() {
        let all = Launch.files(service: false) + Launch.files(service: true), had = Store.defaults.stringArray(forKey: "startKnown").map(Set.init)
        let new = had.map { Self.fresh(all, known: $0) } ?? [], keys = (had ?? []).union(Set(all.map(Self.key)).subtracting(new.map(Self.key))) // one without an answer is told about again after a restart
        if keys != had { Store.defaults.set(keys.sorted(), forKey: "startKnown") }
        let made = new.map { Item(job: $0, maker: Maker.of($0.app?.path ?? $0.program, again: true)) }, there = Set(all.map(\.id))
        DispatchQueue.main.async { let old = Ask.shared.news.filter { n in there.contains(n.id) && (n.busy || n.trouble != nil || !made.contains { $0.id == n.id }) }; Ask.shared.starts(old + made.filter { n in !old.contains { $0.id == n.id } }) }
    }
    /// There was an answer.
    func settled(_ j: Launch.Job) { queue.async { Store.defaults.set(Set(Store.defaults.stringArray(forKey: "startKnown") ?? []).union([Self.key(j)]).sorted(), forKey: "startKnown") } }

    /// Off means off for good, as on the Startup page, where it can be turned on again. A service needs the password of the Mac.
    static func off(_ j: Launch.Job, done: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var no: String?
            if j.service {
                let t = Process(), e = Pipe(); t.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); t.arguments = ["-e", Admin.script(Launch.lines(j, on: false), why: "Deskhand wants to turn off the service \(j.label).")]; t.standardOutput = FileHandle.nullDevice; t.standardError = e
                do { try t.run(); let d = e.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit(); if t.terminationStatus != 0 { no = String(decoding: d, as: UTF8.self).contains("-128") ? Admin.refused : "macOS didn't allow that." } } catch { no = "macOS didn't allow that." }
            } else { no = Launch.set(j, on: false) }
            DispatchQueue.main.async { done(no) }
        }
    }
}

struct StartCard: View {
    @ObservedObject var ask = Ask.shared
    let n: StartNews.Item, more: Int
    var body: some View {
        let path = n.job.app?.path ?? n.job.program, name = n.job.app?.deletingPathExtension().lastPathComponent ?? n.job.label
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: IconCache.icon(path)).resizable().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(name) now starts by itself").font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(n.maker?.text ?? " ").font(.system(size: 12)).foregroundStyle(n.maker == .nobody ? Color.warn : .secondary)
                    Text((n.job.program as NSString).abbreviatingWithTildeInPath).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(n.job.program)
                    if let t = n.trouble { Text(t).font(.system(size: 11.5)).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true) }
                    else { Text(n.job.service ? "With the Mac, for everyone who uses it" : "When you log in").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if more > 0 { Text("\(more) more").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                Spacer()
                Button(n.busy ? "One moment…" : "Turn off") { ask.start(n.id, keep: false) }.buttonStyle(CardButton(main: false)).disabled(n.busy)
                Button("That's fine") { ask.start(n.id, keep: true) }.buttonStyle(CardButton(main: true)).disabled(n.busy)
            }
        }
    }
}
