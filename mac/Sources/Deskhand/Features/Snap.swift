import AppKit
import SwiftUI

enum Spot: String, CaseIterable, Identifiable, Codable {
    case full, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
    case almost, leftThird, middleThird, rightThird, leftTwoThirds, rightTwoThirds, center, restore, nextScreen, pair, minimize
    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: "Fill the screen"; case .almost: "Almost fill"
        case .left: "Left half"; case .right: "Right half"; case .top: "Top half"; case .bottom: "Bottom half"
        case .topLeft: "Top left"; case .topRight: "Top right"; case .bottomLeft: "Bottom left"; case .bottomRight: "Bottom right"
        case .leftThird: "Left third"; case .middleThird: "Middle third"; case .rightThird: "Right third"
        case .leftTwoThirds: "Left two thirds"; case .rightTwoThirds: "Right two thirds"
        case .center: "Center"; case .restore: "Put back"; case .nextScreen: "Next display"
        case .pair: "Last two side by side"; case .minimize: "Minimize"
        }
    }

    /// The part of the screen it takes, in fractions. Nil for actions that aren't a place.
    var part: CGRect? {
        let t = 1.0 / 3
        switch self {
        case .full: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .almost: return CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        case .left: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .right: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .top: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottom: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: return CGRect(x: 0, y: 0, width: t, height: 1)
        case .middleThird: return CGRect(x: t, y: 0, width: t, height: 1)
        case .rightThird: return CGRect(x: 2 * t, y: 0, width: t, height: 1)
        case .leftTwoThirds: return CGRect(x: 0, y: 0, width: 2 * t, height: 1)
        case .rightTwoThirds: return CGRect(x: t, y: 0, width: 2 * t, height: 1)
        default: return nil
        }
    }

    /// The place in `area`, leaving `gap` around windows and the same `gap` between two neighbors.
    func frame(in area: CGRect, gap: CGFloat) -> CGRect? {
        guard let p = part else { return nil }
        let a = area.insetBy(dx: gap / 2, dy: gap / 2)
        return CGRect(x: a.minX + a.width * p.minX, y: a.minY + a.height * p.minY, width: a.width * p.width, height: a.height * p.height)
            .insetBy(dx: gap / 2, dy: gap / 2).integral
    }

    /// Which way a two-finger swipe went. `up` and `right` are finger movement.
    static func swipe(right: CGFloat, up: CGFloat, downMinimizes: Bool) -> Spot? {
        guard hypot(right, up) >= 28 else { return nil }
        let angle = atan2(up, right) * 180 / .pi
        switch angle {
        case 60...120: return .full
        case -120 ... -60: return downMinimizes ? .minimize : .restore
        case -30...30: return .right
        case 150...180, -180 ... -150: return .left
        case 30..<60: return .topRight
        case 120..<150: return .topLeft
        case -60 ..< -30: return .bottomRight
        default: return .bottomLeft
        }
    }

    /// Where a window dragged to `p` would go.
    static func edge(_ p: CGPoint, screen f: CGRect) -> Spot? {
        let near: CGFloat = 4, corner = min(f.height, f.width) * 0.16
        let l = p.x <= f.minX + near, r = p.x >= f.maxX - 1 - near, t = p.y <= f.minY + near, b = p.y >= f.maxY - 1 - near
        if l || r {
            if p.y < f.minY + corner { return l ? .topLeft : .topRight }
            if p.y > f.maxY - corner { return l ? .bottomLeft : .bottomRight }
            return l ? .left : .right
        }
        if t {
            if p.x < f.minX + corner { return .topLeft }
            if p.x > f.maxX - corner { return .topRight }
            return .full
        }
        if b { return p.x < f.minX + f.width / 3 ? .leftThird : p.x > f.maxX - f.width / 3 ? .rightThird : .middleThird }
        return nil
    }
}

/// Moves windows into place and remembers where they were.
final class Snapper {
    static let shared = Snapper()
    let queue = DispatchQueue(label: "snap", qos: .userInteractive)
    private var before: [CGWindowID: CGRect] = [:]
    private var placed: [CGWindowID: CGRect] = [:]
    /// The last move, for the live checks.
    private(set) var last: (spot: Spot, frame: CGRect)?

    /// Apps the user wants left alone: no swipes, edges, shortcuts or shared lines.
    static func skips(_ pid: pid_t) -> Bool {
        let list = Store.shared.now.snapSkips
        guard !list.isEmpty, let a = NSRunningApplication(processIdentifier: pid) else { return false }
        return list.contains { $0.matches(id: a.bundleIdentifier, path: a.bundleURL?.path) }
    }

    static func focused() -> AX? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let a = AX(pid: app.processIdentifier)
        return a.child("AXFocusedWindow") ?? a.child("AXMainWindow") ?? a.windows.first
    }

    func act(_ spot: Spot, on window: AX? = nil, offerOther: Bool = true) {
        SeamDrag.shared.changed()
        queue.async { [self] in
            if spot == .pair { pair(); return }
            guard let w = window ?? Self.focused() else { return }
            place(w, spot)
            if offerOther, Store.shared.now.pickerOn, spot == .left || spot == .right {
                let id = w.windowID
                let other: Spot = spot == .left ? .right : .left
                if let f = w.frame, let s = NSScreen.holding(f) { OtherHalf.shared.offer(other, screen: s, except: id) }
            }
        }
    }

    /// Moves one window. Returns the frame it ended up with.
    @discardableResult func place(_ w: AX, _ spot: Spot) -> CGRect? {
        if spot == .minimize { w.set("AXMinimized", kCFBooleanTrue); return nil }
        guard !w.isFullScreen, let old = w.frame, let screen = NSScreen.holding(old) else { return nil }
        let id = w.windowID, gap = Store.shared.now.gap
        var goal: CGRect?
        switch spot {
        case .restore:
            goal = before[id]
            before[id] = nil; placed[id] = nil
        case .center:
            let u = screen.usable
            goal = CGRect(x: u.midX - old.width / 2, y: max(u.minY, u.midY - old.height / 2), width: old.width, height: old.height)
        case .nextScreen:
            let all = NSScreen.screens
            guard all.count > 1, let i = all.firstIndex(of: screen) else { return nil }
            let a = screen.usable, b = all[(i + 1) % all.count].usable
            goal = CGRect(x: b.minX + (old.minX - a.minX) / a.width * b.width, y: b.minY + (old.minY - a.minY) / a.height * b.height,
                          width: min(b.width, old.width / a.width * b.width), height: min(b.height, old.height / a.height * b.height))
        default:
            goal = spot.frame(in: screen.usable, gap: gap)
        }
        guard let goal else { return nil }
        if spot.part != nil {
            // Going from one place to another keeps the original size to go back to.
            if placed[id].map({ !close($0, old) }) ?? true { before[id] = old }
        }
        let got = put(w, goal, edges: spot.part)
        last = (spot, got)
        if spot.part != nil { placed[id] = got }
        if before.count > 400 { before.removeAll(); placed.removeAll() }
        return got
    }

    /// Puts a window exactly there, for a saved layout. "Put back" still knows where it was.
    func fit(_ w: AX, _ r: CGRect) {
        guard let old = w.frame, !close(old, r) else { return }
        let id = w.windowID
        if placed[id].map({ !close($0, old) }) ?? true { before[id] = old }
        var got = put(w, r, edges: nil)
        if !close(got, r) { got = put(w, r, edges: nil) } // on its way to another screen, macOS may have kept it small enough for the first one
        placed[id] = got
    }

    /// The line beside a snapped window was dragged: it still counts as snapped, so "Put back" keeps working.
    func sized(_ id: CGWindowID, _ f: CGRect) { if placed[id] != nil { placed[id] = f } }

    private func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.width - b.width) < 3 && abs(a.height - b.height) < 3
    }

    private func put(_ w: AX, _ r: CGRect, edges: CGRect?) -> CGRect {
        // Apps with this flag animate their own resizing and end up in the wrong place.
        let app = AX(pid: w.pid)
        let fancy = app.bool("AXEnhancedUserInterface") ?? false
        if fancy { app.set("AXEnhancedUserInterface", kCFBooleanFalse) }
        defer { if fancy { app.set("AXEnhancedUserInterface", kCFBooleanTrue) } }
        w.resize(to: r.size); w.move(to: r.origin); w.resize(to: r.size)
        guard var got = w.frame else { return r }
        // A window that refuses to get that small stays against its edge instead of hanging off the screen.
        if let e = edges, got.width > r.width + 2 || got.height > r.height + 2 {
            var o = r.origin
            if e.maxX > 0.99 && e.minX > 0.01 { o.x = r.maxX - got.width }
            if e.maxY > 0.99 && e.minY > 0.01 { o.y = r.maxY - got.height }
            w.move(to: o)
            got.origin = o
        }
        return got
    }

    /// The window in front goes left, the one behind it goes right.
    private func pair() {
        guard let first = Self.focused(), let f = first.frame, let s = NSScreen.holding(f) else { return }
        let id = first.windowID
        let next = ScreenWindow.list().first {
            $0.layer == 0 && $0.id != id && $0.alpha > 0.05 && $0.frame.width > 200 && $0.frame.height > 150
                && NSScreen.holding($0.frame) == s && !Self.skips($0.pid) && $0.ax?.closeButton != nil
        }
        place(first, .left)
        if let n = next?.ax { place(n, .right); n.el.raise() }
        first.el.raise()
    }
}

extension AXUIElement { func raise() { AX(self).act(kAXRaiseAction) } }

/// The see-through shape that shows where a window is about to land.
final class Ghost {
    static let shared = Ghost()
    private var panel: NSPanel?
    private var shown: Spot?

    func show(_ spot: Spot?, screen: NSScreen?, at cursor: CGPoint) {
        guard spot != shown else { return }
        shown = spot
        guard let spot, let screen else { hide(); return }
        let frame = spot.frame(in: screen.usable, gap: Store.shared.now.gap)
            ?? CGRect(x: cursor.x - 80, y: cursor.y + 16, width: 160, height: 54)
        let p = panel ?? make()
        panel = p
        let fresh = !p.isVisible
        p.contentView = NSHostingView(rootView: GhostView(spot: spot))
        let to = NSScreen.flip(frame)
        if fresh {
            p.setFrame(to.insetBy(dx: to.width * 0.04, dy: to.height * 0.04), display: true)
            p.alphaValue = 0
            p.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.16; c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().setFrame(to, display: true); p.animator().alphaValue = 1
        }
    }
    func hide() {
        shown = nil
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; p.animator().alphaValue = 0 }) { [weak self] in
            if self?.shown == nil { p.orderOut(nil) }
        }
    }
    private func make() -> NSPanel {
        let p = NSPanel.overlay(level: .floating)
        p.ignoresMouseEvents = true
        return p
    }
}

extension NSPanel {
    static func overlay(level: NSWindow.Level) -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = level; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        return p
    }
}

struct GhostView: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let spot: Spot
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.brand.opacity(0.20))
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.brand.opacity(0.9), lineWidth: 2)
            if spot.part == nil {
                Text(spot.label).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 7).background(Color.brandDeep, in: Capsule())
            }
        }
    }
}

/// After one window takes half the screen, shows the other windows to pick from for the empty half.
final class OtherHalf {
    static let shared = OtherHalf()
    struct Item: Identifiable { let id: CGWindowID; let title: String; let app: String; let icon: NSImage; let ax: AX }
    private var panel: NSPanel?
    private var monitors: [Any] = []

    /// Called on the snapping queue, because asking every app for its windows can take a moment.
    func offer(_ side: Spot, screen: NSScreen, except: CGWindowID) {
        let area = screen.usable
        guard let slot = side.frame(in: area, gap: Store.shared.now.gap) else { return }
        let list = ScreenWindow.list().filter {
            $0.layer == 0 && $0.id != except && $0.alpha > 0.05 && $0.frame.width > 180 && $0.frame.height > 120
        }
        // The other half is already taken by a window that fits it: nothing to ask.
        if let top = list.first(where: { NSScreen.holding($0.frame) == screen }), abs(top.frame.minX - slot.minX) < 4, abs(top.frame.width - slot.width) < 4 { return }
        var items: [Item] = []
        for w in list.prefix(24) {
            guard items.count < 12, !Snapper.skips(w.pid), let ax = w.ax, ax.subrole == "AXStandardWindow",
                  let app = NSRunningApplication(processIdentifier: w.pid) else { continue }
            let name = app.localizedName ?? w.owner
            items.append(Item(id: w.id, title: ax.title.isEmpty ? name : ax.title, app: name, icon: app.icon ?? NSImage(), ax: ax))
        }
        guard !items.isEmpty else { return }
        DispatchQueue.main.async { self.show(items, side: side, slot: slot) }
    }

    private func show(_ items: [Item], side: Spot, slot: CGRect) {
        hide()
        let p = NSPanel.overlay(level: .floating)
        p.contentView = FirstClickView(rootView: OtherHalfView(items: items) { [weak self] i in
            self?.hide()
            guard let i else { return }
            NSRunningApplication(processIdentifier: i.ax.pid)?.activate()
            Snapper.shared.queue.async { Snapper.shared.place(i.ax, side); i.ax.el.raise() }
        })
        p.setFrame(NSScreen.flip(slot), display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; p.animator().alphaValue = 1 }
        panel = p
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] _ in self?.hide() } as Any,
        ]
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak p] in if let p, self?.panel === p { self?.hide() } }
    }
    func hide() {
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        panel?.orderOut(nil); panel = nil
    }
}

struct OtherHalfView: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let items: [OtherHalf.Item]
    let done: (OtherHalf.Item?) -> Void
    @State private var over: CGWindowID?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial)
                .contentShape(Rectangle()).onTapGesture { done(nil) }
            VStack(spacing: 18) {
                Text("What goes on this side?").font(.system(size: 17, weight: .semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 12)], spacing: 12) {
                    ForEach(items) { i in
                        Button { done(i) } label: {
                            VStack(spacing: 8) {
                                Image(nsImage: i.icon).resizable().frame(width: 52, height: 52)
                                Text(i.title).font(.system(size: 12, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: 116).padding(8)
                            .background(over == i.id ? Color.brand.opacity(0.28) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain).onHover { over = $0 ? i.id : nil }
                    }
                }
                .frame(maxWidth: 620)
            }
            .padding(24)
        }
        .focusEffectDisabled()
    }
}

/// Whether macOS's own drag-to-the-edge is on. Two apps answering the same drag would fight, so only one may.
enum AppleTiling {
    static let domain = "com.apple.WindowManager" as CFString
    static let keys = ["EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag"]
    static var on: Bool {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15, !CommandLine.arguments.contains("edge") else { return false }
        CFPreferencesAppSynchronize(domain)
        return keys.contains { CFPreferencesCopyAppValue($0 as CFString, domain) as? Bool ?? true }
    }
    static func set(_ on: Bool) {
        for k in keys { CFPreferencesSetAppValue(k as CFString, on as CFBoolean, domain) }
        CFPreferencesAppSynchronize(domain)
    }
}
