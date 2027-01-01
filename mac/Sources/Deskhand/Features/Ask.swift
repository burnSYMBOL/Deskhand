import AppKit
import CPriv
import Security
import SwiftUI

/// Asks before a program goes online for the first time. The firewall cuts it off at its first try and keeps it off until there is an answer.
enum Newcomer {
    /// Parts of macOS. They are never asked about: without them the whole Mac would be offline.
    static func isApple(_ path: String) -> Bool {
        path.isEmpty || path.hasPrefix("/System/") || path.hasPrefix("/usr/") && !path.hasPrefix("/usr/local/") || path.hasPrefix("/bin/") || path.hasPrefix("/sbin/") || path.hasPrefix("/Library/Apple/") || path == "/Applications/Safari.app" || path.hasPrefix("/Applications/Safari.app/")
    }
    /// The outermost app a file is part of.
    static func app(_ path: String) -> String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }
    /// What the user is asked about: the app a process is part of or works for, or else its own file. Nil for macOS.
    static func who(own: String, boss: String) -> String? {
        if !isApple(own), let a = app(own) { return a }
        if let a = app(boss) { return isApple(boss) ? nil : a } // a tool run by an app, also one from macOS such as curl. Started in Terminal it counts as Terminal.
        return isApple(own) ? nil : own
    }
    static func who(_ pid: pid_t) -> String? {
        let own = Firewall.path(pid); if own.isEmpty { return nil }
        let b = dh_responsible(pid); return who(own: own, boss: b > 1 && b != pid ? Firewall.path(b) : "")
    }
    /// Only programs of this user can be held back.
    static func isMine(_ pid: pid_t) -> Bool { var i = proc_bsdshortinfo(); return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0 && i.pbsi_uid == getuid() }

    /// Everything that is on this Mac now, so only what comes later is new.
    static func present() -> [String] {
        var out = Set<String>()
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in e { if u.pathExtension == "app" { out.insert(u.path); e.skipDescendants() } else if e.level > 3 { e.skipDescendants() } }
        }
        var pids = [pid_t](repeating: 0, count: 4096); let n = Int(proc_listallpids(&pids, Int32(pids.count * 4)))
        for p in pids[0..<max(0, min(n, pids.count))] where p > 1 { if let w = who(p) { out.insert(w) } }
        return out.sorted()
    }
}

/// Who signed a program. Says who made it, not whether it is safe.
enum Maker: Equatable {
    case apple, store, known(String), nobody
    var text: String { switch self { case .apple: "Made by Apple"; case .store: "From the App Store"; case .known(let n): "Made by \(n)"; case .nobody: "No known maker" } }
    /// From the name on the certificate, and whether the signature holds.
    static func read(_ name: String?, _ holds: Bool) -> Maker {
        guard holds, let name else { return .nobody }
        if name == "Software Signing" || name == "macOS Software Signing" { return .apple }
        if name.hasPrefix("Apple Mac OS Application Signing") { return .store }
        guard name.hasPrefix("Developer ID Application: ") else { return .nobody } // made at home, or for testing
        var n = String(name.dropFirst(26)); if n.hasSuffix(")"), let i = n.range(of: " (", options: .backwards) { n = String(n[..<i.lowerBound]) }
        return .known(n)
    }
    private static var had: [String: Maker] = [:], lock = NSLock()
    static func seen(_ path: String) -> Maker? { lock.lock(); defer { lock.unlock() }; return had[path] }
    /// Reads the program from disk, so never on the main thread.
    static func of(_ path: String, again: Bool = false) -> Maker { if !again, let m = seen(path) { return m }; return read(path).maker }
    /// Also what stays the same when the maker's name changes: the number Apple gave the maker. Empty without a known maker.
    static func read(_ path: String) -> (maker: Maker, key: String) {
        var team = ""
        var code: SecStaticCode?, info: CFDictionary?, need: SecRequirement?, m = Maker.nobody
        if SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code {
            SecRequirementCreateWithString("anchor apple generic" as CFString, [], &need)
            let holds = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), need) == errSecSuccess // the program itself, not every picture in it
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
            let c = ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first
            m = read(c.flatMap { SecCertificateCopySubjectSummary($0) as String? }, holds); team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String ?? ""
        }
        lock.lock(); had[path] = m; lock.unlock(); return (m, m == .nobody ? "" : m == .apple ? "Apple" : team.isEmpty ? m.text : team)
    }
}

/// The question, in the corner of the screen. It never takes the keyboard, so nobody says yes by typing. Main thread only.
final class Ask: ObservableObject {
    static let shared = Ask()
    struct Want: Identifiable, Equatable { let path: String; var maker: Maker?; var place: String?; var was: String?; var id: String { path } }
    @Published private(set) var wants: [Want] = []
    @Published private(set) var news: [StartNews.Item] = []
    private var panel: NSPanel?, later = Set<String>() // closed without an answer: held back until Deskhand starts again

    /// Things that now start by themselves.
    func starts(_ l: [StartNews.Item]) { if news != l { news = l; show() } }
    func start(_ id: String, keep: Bool) {
        guard let i = news.firstIndex(where: { $0.id == id }) else { return }
        if keep { StartNews.shared.settled(news[i].job); news.remove(at: i); show(); return }
        news[i].busy = true; news[i].trouble = nil; show()
        StartNews.off(news[i].job) { no in if let i = self.news.firstIndex(where: { $0.id == id }) { if no == nil { StartNews.shared.settled(self.news[i].job); self.news.remove(at: i) } else { self.news[i].busy = false; self.news[i].trouble = no } }; self.show() }
    }
    /// `was` is who made it before, when that has changed.
    func wants(_ path: String, was: String? = nil) {
        guard Store.shared.p.askOn else { return }; if was != nil { Store.shared.p.askKnown.removeAll { $0 == path } }
        guard Store.shared.p.askOn, !later.contains(path), !wants.contains(where: { $0.path == path }) else { return }
        wants.append(Want(path: path, was: was ?? Makers.has(path).flatMap { $0.key == "" ? nil : $0.name })); show()
        DispatchQueue.global(qos: .userInitiated).async { let m = Maker.of(path); DispatchQueue.main.async { if let i = self.wants.firstIndex(where: { $0.path == path }) { self.wants[i].maker = m } } }
    }
    func place(_ path: String, _ to: String) { if let i = wants.firstIndex(where: { $0.path == path }), wants[i].place == nil { wants[i].place = to } }
    enum Answer { case allow, block, later }
    func answer(_ path: String, _ a: Answer) {
        wants.removeAll { $0.path == path }
        switch a {
        case .later: later.insert(path)
        case .allow: // first who made it, then the yes, or its next try would bring the same question again
            later.insert(path); Makers.accept(path) { DispatchQueue.main.async { self.later.remove(path); if !Store.shared.p.askKnown.contains(path) { Store.shared.p.askKnown.append(path) } } }
        case .block: var p = Store.shared.p; if !p.askKnown.contains(path) { p.askKnown.append(path) }; p.block(AppRef(url: URL(fileURLWithPath: path))); Store.shared.p = p
        }
        show()
    }
    /// The mode was switched off, or an app was let online some other way.
    func update() {
        let p = Store.shared.p
        if !p.askOn || !p.netOn { wants = []; later = [] } else { wants.removeAll { p.askKnown.contains($0.path) }; later.subtract(p.askKnown) }
        show()
    }
    var height: CGFloat { panel?.frame.height ?? 0 }
    private func show() {
        guard !wants.isEmpty || !news.isEmpty else { panel?.orderOut(nil); panel = nil; return }
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = Clicks(rootView: AskCard()); panel = p
        }
        DispatchQueue.main.async { [self] in
            guard let p = panel, let v = p.contentView, let s = NSScreen.main else { return }
            let z = v.fittingSize; p.setFrame(NSRect(x: s.visibleFrame.maxX - z.width - 14, y: s.visibleFrame.maxY - z.height - 14, width: z.width, height: z.height), display: true); p.orderFrontRegardless()
        }
    }
    /// The first click counts, also when another app is in front.
    private final class Clicks: NSHostingView<AskCard> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }
    func fake(_ w: [Want], _ n: [StartNews.Item] = []) { wants = w; news = n }
}

/// The card is never the active window, and macOS would show its own buttons gray there.
struct CardButton: ButtonStyle {
    let main: Bool
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(main ? .white : .primary).padding(.horizontal, 15).frame(height: 30)
            .background(main ? Color.brandDeep : Color.line.opacity(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous)).brightness(c.isPressed ? -0.08 : 0).contentShape(Rectangle())
    }
}

struct AskCard: View {
    @ObservedObject var ask = Ask.shared
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    var body: some View {
        Group { if ask.wants.isEmpty, let n = ask.news.first { StartCard(n: n, more: ask.news.count - 1) } else { question } }
            .padding(16).frame(width: 360)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.line))
    }
    @ViewBuilder private var question: some View {
        if let w = ask.wants.first {
            let a = AppRef(url: URL(fileURLWithPath: w.path))
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top, spacing: 12) {
                    Image(nsImage: a.icon).resizable().frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(changed(w) ? "\(a.name) is not from the same maker any more" : "\(a.name) wants to go online").font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        if changed(w), let was = w.was { Text("Before: \(was.prefix(1).lowercased() + was.dropFirst())").font(.system(size: 12)).foregroundStyle(.secondary) }
                        Text(w.maker.map { changed(w) ? "Now: \($0.text.prefix(1).lowercased() + $0.text.dropFirst())" : $0.text } ?? " ").font(.system(size: 12)).foregroundStyle(w.maker == .nobody ? Color.warn : .secondary)
                        Text((w.path as NSString).abbreviatingWithTildeInPath).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(w.path)
                        if let p = w.place { Text("To \(p)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    Spacer(minLength: 0)
                    Button { ask.answer(w.path, .later) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help("Decide later. It stays offline until then").accessibilityLabel("Decide later")
                }
                HStack(spacing: 8) {
                    if ask.wants.count + ask.news.count > 1 { Text("\(ask.wants.count + ask.news.count - 1) more").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Keep offline") { ask.answer(w.path, .block) }.buttonStyle(CardButton(main: false))
                    Button("Allow") { ask.answer(w.path, .allow) }.buttonStyle(CardButton(main: true))
                }
            }
        }
    }
    private func changed(_ w: Ask.Want) -> Bool { w.was != nil && w.maker.map { $0.text != w.was } ?? true }
}
