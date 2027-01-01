import AppKit

/// A warm color over every screen in the evening. It goes into the screen's color table once, so it costs nothing while it is on, and macOS puts the normal table back should Deskhand ever crash.
final class Night {
    static let shared = Night()
    static let none = [1.0, 1, 1]
    private var timer: Timer?, tokens: [Any] = []

    /// What red, green and blue are multiplied with. The color goes from yellow over orange to red.
    static func tint(strong: Double, color: Double) -> [Double] {
        let s = min(1, max(0, strong)), c = min(1, max(0, color)), yellow = [1, 0.86, 0.3], orange = [1, 0.56, 0.1], red = [1, 0.14, 0.04]
        let to = (0..<3).map { c < 0.5 ? yellow[$0] + (orange[$0] - yellow[$0]) * c * 2 : orange[$0] + (red[$0] - orange[$0]) * (c - 0.5) * 2 }
        return to.map { 1 + ($0 - 1) * s }
    }
    /// Whether it is that time, also over midnight. The same time twice means always.
    static func due(_ minute: Int, from: Int, to: Int) -> Bool { from == to ? true : from < to ? (from..<to).contains(minute) : minute >= from || minute < to }
    /// When that changes next.
    static func next(_ now: Date, from: Int, to: Int, _ c: Calendar = .current) -> Date? {
        from == to ? nil : [from, to].compactMap { c.nextDate(after: now, matching: DateComponents(hour: $0 / 60, minute: $0 % 60, second: 0), matchingPolicy: .nextTime) }.min()
    }
    static func wanted(_ p: Prefs, now: Date = Date()) -> Bool {
        let m = Calendar.current.dateComponents([.hour, .minute], from: now); return p.nightOn && (!p.nightTimed || due((m.hour ?? 0) * 60 + (m.minute ?? 0), from: p.nightFrom, to: p.nightTo))
    }
    /// On the main thread. With set hours there is one timer, for the next change.
    func update() {
        let p = Store.shared.now; timer?.invalidate(); timer = nil
        Bright.shared.tint = Self.wanted(p) ? Self.tint(strong: p.nightStrong, color: p.nightColor) : Self.none
        guard p.nightOn, p.nightTimed, let at = Self.next(Date(), from: p.nightFrom, to: p.nightTo) else { drop(); return }
        let t = Timer(fire: at.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in self?.update() }; t.tolerance = 5; RunLoop.main.add(t, forMode: .common); timer = t
        guard tokens.isEmpty else { return } // a timer doesn't count the time asleep
        tokens = [NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.update() }] + [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange].map { NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in self?.update() } }
    }
    private func drop() { tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }; tokens = [] }
}
