import AppKit
import SwiftUI

/// One month as rows of seven days, starting on the weekday the user's region starts with.
struct Month: Equatable {
    var first: Date
    static func start(of d: Date, _ c: Calendar = .current) -> Date { c.date(from: c.dateComponents([.year, .month], from: d))! }
    init(_ d: Date, _ c: Calendar = .current) { first = Self.start(of: d, c) }
    func moved(_ n: Int, _ c: Calendar = .current) -> Month { Month(c.date(byAdding: .month, value: n, to: first)!, c) }
    /// Always six weeks, so the window never jumps.
    func days(_ c: Calendar = .current) -> [Date] {
        let back = (c.component(.weekday, from: first) - c.firstWeekday + 7) % 7
        return (0..<42).map { c.date(byAdding: .day, value: $0 - back, to: first)! }
    }
    static func names(_ c: Calendar = .current) -> [String] { let n = c.veryShortStandaloneWeekdaySymbols; return (0..<7).map { n[($0 + c.firstWeekday - 1) % 7] } }
}

/// The calendar in Deskhand's menu, and the optional icon of its own in the menu bar. macOS says when a new day starts, so it never has to look at the clock.
final class MenuCalendar: NSObject, NSPopoverDelegate {
    static let shared = MenuCalendar()
    private var item: NSStatusItem?, pop: NSPopover?, tokens: [Any] = []
    func update() {
        let p = Store.shared.now
        guard p.calendarOn else { pop?.close(); if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; tokens.forEach(NotificationCenter.default.removeObserver); tokens = []; return }
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); i.autosaveName = "deskhand.calendar"; i.button?.target = self; i.button?.action = #selector(click); item = i
            for n in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification] { tokens.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.update() }) }
        }
        let now = Date()
        item?.button?.image = p.calendarText ? nil : Self.icon(Calendar.current.component(.day, from: now))
        item?.button?.title = p.calendarText ? now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) : ""
        item?.button?.toolTip = now.formatted(date: .complete, time: .omitted)
    }
    static func entry(in m: NSMenu) -> NSMenuItem {
        let i = NSMenuItem(title: "Calendar", action: nil, keyEquivalent: ""), v = NSHostingView(rootView: CalendarView(done: { [weak m] in m?.cancelTracking() }).frame(maxWidth: .infinity))
        v.frame.size = v.fittingSize; v.autoresizingMask = .width; i.view = v; return i
    }
    static func icon(_ day: Int) -> NSImage {
        let i = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { _ in
            let page = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 17, height: 15.5), xRadius: 3.5, yRadius: 3.5); NSColor.black.setFill(); page.fill()
            let t = NSAttributedString(string: "\(day)", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.black]), s = t.size()
            NSGraphicsContext.current?.compositingOperation = .destinationOut // the number is cut out of the page
            t.draw(at: NSPoint(x: 9.5 - s.width / 2, y: 8.2 - s.height / 2)); return true
        }
        i.isTemplate = true; return i
    }
    var button: NSStatusBarButton? { item?.button }
    func press() { click() }
    @objc private func click() {
        if let pop { pop.close(); return }
        guard let b = item?.button else { return }
        let p = NSPopover(); p.behavior = .transient; p.delegate = self; p.contentViewController = NSHostingController(rootView: CalendarView()); p.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); pop = p
        p.contentViewController?.view.window?.makeKey()
    }
    func popoverDidClose(_ n: Notification) { pop?.contentViewController = nil; pop = nil }
}

struct CalendarView: View {
    @State var month = Month(Date())
    var done: () -> Void = {}
    @ObservedObject var store = Store.shared
    private let cal = Calendar.current
    var body: some View {
        let days = month.days()
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Text(month.first.formatted(.dateTime.month(.wide).year())).font(.system(size: 15, weight: .semibold))
                Spacer()
                arrow("chevron.left", "Month before") { month = month.moved(-1) }
                Button { month = Month(Date()) } label: { Circle().fill(Color.brand).frame(width: 7, height: 7).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help("Today").accessibilityLabel("Today").keyboardShortcut("t", modifiers: [])
                arrow("chevron.right", "Next month") { month = month.moved(1) }
            }
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow {
                    if store.p.calendarWeeks { Text("").frame(width: 22) }
                    ForEach(Array(Month.names().enumerated()), id: \.offset) { _, n in Text(n).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 32, height: 18) }
                }
                ForEach(0..<6, id: \.self) { r in
                    GridRow {
                        if store.p.calendarWeeks { Text("\(cal.component(.weekOfYear, from: days[r * 7]))").font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary).frame(width: 22) }
                        ForEach(0..<7, id: \.self) { c in day(days[r * 7 + c]) }
                    }
                }
            }
            Button("Open Calendar") { done(); NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) }.buttonStyle(.link).font(.system(size: 12)).tint(.brand)
        }
        .padding(14).background(KeyArrows { month = month.moved($0) })
    }
    private func arrow(_ s: String, _ t: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: s).font(.system(size: 12, weight: .semibold)).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help(t).accessibilityLabel(t) }
    private func day(_ d: Date) -> some View {
        let today = cal.isDateInToday(d), here = cal.isDate(d, equalTo: month.first, toGranularity: .month)
        return Text("\(cal.component(.day, from: d))").font(.system(size: 13, weight: today ? .bold : .regular)).monospacedDigit().foregroundStyle(today ? AnyShapeStyle(.white) : here ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 32, height: 28).background(today ? Color.brandDeep : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .help(d.formatted(date: .complete, time: .omitted)).accessibilityLabel(d.formatted(date: .complete, time: .omitted))
    }
}
/// The left and right arrow keys turn the page.
private struct KeyArrows: View {
    let go: (Int) -> Void
    var body: some View { ZStack { Button("") { go(-1) }.keyboardShortcut(.leftArrow, modifiers: []); Button("") { go(1) }.keyboardShortcut(.rightArrow, modifiers: []) }.opacity(0).accessibilityHidden(true) }
}
