import AppKit
import Carbon
import SwiftUI

/// What is selected right now, and where.
struct Selection {
    /// Nil when the app won't say; the text is then read by copying it once a button needs it.
    var text: String?
    /// From the top left of the main screen.
    var frame: CGRect
    var editable: Bool
    var element: AX?
    /// Better spellings, when it is one misspelled word that can be changed.
    var words: [String] = []

    var link: URL? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.count < 2000, !t.contains(where: \.isWhitespace),
              let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
              let m = d.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), m.range.length == (t as NSString).length else { return nil }
        return m.url
    }

    /// Reads the selection of the app in front. Call off the main thread: a busy app can take a moment to answer.
    static func read(near p: CGPoint, pid: pid_t) -> Selection? {
        let app = AX(pid: pid, timeout: 0.4)
        guard let el = app.child("AXFocusedUIElement") else { return nil }
        if el.subrole == "AXSecureTextField" { return nil } // never touch passwords
        let role = el.role
        let editable = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) && el.canSet("AXValue") || el.canSet("AXSelectedText")
        var text = el.string("AXSelectedText")
        var where_: CGRect?
        if let r = el.raw("AXSelectedTextRange") { where_ = AX.rect(el.param("AXBoundsForRange", r)) }
        if text?.isEmpty ?? true, let r = el.raw("AXSelectedTextMarkerRange") {
            text = el.param("AXStringForTextMarkerRange", r) as? String
            where_ = AX.rect(el.param("AXBoundsForTextMarkerRange", r))
        }
        if let t = text, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Some apps report nonsense positions. Trust one only when it is near where the mouse just was.
            let near = where_.map { $0.width > 1 && $0.height > 1 && $0.height < 3000 && $0.insetBy(dx: -60, dy: -60).contains(p) } ?? false
            return Selection(text: t, frame: near ? where_! : CGRect(x: p.x - 1, y: p.y - 10, width: 2, height: 20), editable: editable, element: el)
        }
        return nil
    }
}

enum Keys {
    /// The key that types this letter on the current keyboard, so ⌘C is right on every layout.
    static func code(for letter: Character) -> CGKeyCode {
        let fallback: [Character: Int] = ["x": kVK_ANSI_X, "c": kVK_ANSI_C, "v": kVK_ANSI_V]
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return CGKeyCode(fallback[letter] ?? 0) }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw in
            let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            for k in 0..<UInt16(51) {
                var dead: UInt32 = 0, n = 0, out = [UniChar](repeating: 0, count: 4)
                UCKeyTranslate(layout, k, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &out)
                if n == 1, String(utf16CodeUnits: out, count: 1) == String(letter) { return CGKeyCode(k) }
            }
            return CGKeyCode(fallback[letter] ?? 0)
        }
    }
    static func command(_ letter: Character) {
        let code = code(for: letter), src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = down ? .maskCommand : [] // let go with Command still marked, macOS believes it is held from then on
            e?.post(tap: .cgSessionEventTap)
        }
    }
}

/// The little bar that appears next to selected text.
final class TextBar {
    static let shared = TextBar()
    private var monitors: [Any] = []
    private var panel: NSPanel?
    private var selection: Selection?
    private var downAt = CGPoint.zero
    private var ticket = 0
    private let queue = DispatchQueue(label: "textbar", qos: .userInitiated)
    private lazy var voice = NSSpeechSynthesizer() // loads a lot, so only once something is read out
    private var front: Any?

    func update() {
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        if let front { NSWorkspace.shared.notificationCenter.removeObserver(front) }; front = nil
        hide()
        guard Store.shared.now.barOn, AX.trusted else { return }
        let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .keyDown, .scrollWheel, .flagsChanged]) { [weak self] e in self?.event(e) }
        if let m { monitors.append(m) }
        front = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.hide()
            // Apps built on Electron only describe their text once they are asked to.
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.wake(a) }
        }
        if let a = NSWorkspace.shared.frontmostApplication { wake(a) }
    }
    private func wake(_ a: NSRunningApplication) {
        let pid = a.processIdentifier
        guard !Self.own(a) else { return }
        queue.async { AX(pid: pid).set("AXManualAccessibility", kCFBooleanTrue) }
    }

    private func event(_ e: NSEvent) {
        let p = NSScreen.flip(NSEvent.mouseLocation)
        switch e.type {
        case .leftMouseDown: downAt = p; hide()
        case .leftMouseUp:
            let dragged = hypot(p.x - downAt.x, p.y - downAt.y) > 5
            if dragged || e.clickCount >= 2 { look(at: p, after: 0.02) }
        case .flagsChanged:
            if Store.shared.now.barKeyboard, wantsKeys, !e.modifierFlags.contains(.shift), !e.modifierFlags.contains(.command) { wantsKeys = false; look(at: nil, after: 0.2) }
        case .keyDown:
            hide()
            let arrows = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End].contains(Int(e.keyCode))
            wantsKeys = arrows && e.modifierFlags.contains(.shift) || e.modifierFlags.contains(.command) && e.charactersIgnoringModifiers == "a"
        default: hide()
        }
    }
    private var wantsKeys = false
    /// Deskhand's own window, which runs as a second program.
    private static func own(_ a: NSRunningApplication) -> Bool { a.processIdentifier == getpid() || a.bundleIdentifier != nil && a.bundleIdentifier == Bundle.main.bundleIdentifier }

    private func look(at p: CGPoint?, after: Double) {
        ticket += 1
        let mine = ticket
        guard let app = NSWorkspace.shared.frontmostApplication, !Self.own(app),
              !Store.shared.now.barSkips.contains(where: { $0.matches(id: app.bundleIdentifier, path: app.bundleURL?.path) }) else { return }
        let pid = app.processIdentifier, point = p ?? NSScreen.flip(NSEvent.mouseLocation), beam = Self.onText
        queue.asyncAfter(deadline: .now() + after) {
            var s = Selection.read(near: point, pid: pid), n = 0
            // An app needs a moment to select the text, some more than others. Take the answer once it is the same twice.
            while p != nil, n < 6 {
                n += 1; usleep(20_000)
                let next = Selection.read(near: point, pid: pid)
                if let a = s, let b = next, a.text == b.text, a.frame == b.frame { break }
                s = next
            }
            // The app gives no text away: show the basic buttons if its own Copy command says something is selected.
            if s == nil, beam, p != nil, Self.menuAllows("C", pid: pid) {
                let field = AX(pid: pid).child("AXFocusedUIElement")
                if field?.subrole != "AXSecureTextField", field?.raw("AXSelectedText") == nil {
                    s = Selection(text: nil, frame: CGRect(x: point.x - 1, y: point.y - 10, width: 2, height: 20), editable: Self.menuAllows("X", pid: pid), element: nil)
                }
            }
            if let t = s?.text, s?.editable == true, Store.shared.now.barSpell { s?.words = Spelling.ideas(for: t) }
            DispatchQueue.main.async { if let s, mine == self.ticket { self.show(s) } }
        }
    }

    /// The cursor is the text cursor.
    static var onText: Bool {
        guard let c = NSCursor.currentSystem else { return false }
        return c.image.size == NSCursor.iBeam.image.size && c.hotSpot == NSCursor.iBeam.hotSpot
    }

    /// Whether the app's menu has this ⌘ shortcut switched on.
    static func menuAllows(_ key: String, pid: pid_t) -> Bool {
        guard let bar = AX(pid: pid).child("AXMenuBar") else { return false }
        for menu in bar.children().dropFirst(2).prefix(4) {
            for i in menu.children().first?.children() ?? [] where i.string("AXMenuItemCmdChar") == key && (i.raw("AXMenuItemCmdModifiers") as? Int ?? 0) == 0 {
                return i.bool("AXEnabled") ?? false
            }
        }
        return false
    }

    static func buttons(for s: Selection, canPaste: Bool) -> [BarButton] {
        Store.shared.now.barButtons.filter { b in
            guard b.on else { return false }
            switch b.kind {
            case .cut, .upper, .lower, .title: return s.editable
            case .paste: return s.editable && canPaste
            case .link: return s.link != nil
            default: return true
            }
        }
    }

    func show(_ s: Selection) {
        let list = Self.buttons(for: s, canPaste: NSPasteboard.general.canReadObject(forClasses: [NSString.self, NSImage.self, NSURL.self]))
        guard !list.isEmpty || !s.words.isEmpty else { return }
        hide()
        selection = s
        let p = NSPanel.overlay(level: .popUpMenu)
        let above = s.frame.minY - (s.words.isEmpty || list.isEmpty ? 58 : 93) > (NSScreen.containing(s.frame.origin)?.usable.minY ?? 0)
        let state = BarState()
        let host = FirstClickView(rootView: BarView(buttons: list, words: s.words, above: above, state: state, pick: { [weak self] in self?.correct($0) }) { [weak self] in self?.run($0) })
        host.safeAreaRegions = []
        let size = host.fittingSize
        let screen = (NSScreen.containing(CGPoint(x: s.frame.midX, y: s.frame.midY)) ?? NSScreen.main)?.usable ?? .zero
        let want = s.frame.midX - size.width / 2
        let x = min(max(want, screen.minX + 4), max(screen.minX + 4, screen.maxX - size.width - 4))
        state.nudge = want - x
        let y = above ? s.frame.minY - size.height + 4 : s.frame.maxY - 4
        p.contentView = host
        p.setFrame(NSScreen.flip(CGRect(origin: CGPoint(x: x, y: y), size: size)), display: true)
        p.orderFrontRegardless()
        panel = p
        fade(p, after: 7)
    }
    private func fade(_ p: NSPanel, after: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self, weak p] in
            guard let self, let p, self.panel === p else { return }
            if p.frame.contains(NSEvent.mouseLocation) { self.fade(p, after: 2) } else { self.hide() }
        }
    }

    func hide() { ticket += 1; panel?.orderOut(nil); panel = nil; selection = nil }
    var isShowing: Bool { panel != nil }
    var frame: CGRect? { panel.map { NSScreen.flip($0.frame) } }

    /// Puts the picked word where the wrong one is, and leaves spaces and commas around it alone.
    private func correct(_ w: String) {
        guard let t = selection?.text, let old = Spelling.word(in: t) else { return }
        hide(); replace(old.before + w + old.after)
    }
    private func run(_ b: BarButton) {
        guard let s = selection else { return }
        hide()
        switch b.kind {
        case .cut: Keys.command("x")
        case .copy: Keys.command("c")
        case .paste: Keys.command("v")
        default: text(of: s) { self.use(b, $0, s) }
        }
    }

    private func use(_ b: BarButton, _ text: String, _ s: Selection) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch b.kind {
        case .link: if let u = s.link { NSWorkspace.shared.open(u) }
        case .url: if let u = Self.address(b.value, clean) { NSWorkspace.shared.open(u) }
        case .define: if let u = Self.address("dict://{text}", clean) { NSWorkspace.shared.open(u) }
        case .speak: if voice.isSpeaking { voice.stopSpeaking() } else { voice.startSpeaking(clean) }
        case .shortcut: if let u = Self.address("shortcuts://run-shortcut?name=\(Self.escape(b.value))&input=text&text={text}", clean) { NSWorkspace.shared.open(u) }
        case .upper, .lower, .title: replace(Self.recase(text, b.kind))
        default: break
        }
    }

    static func recase(_ t: String, _ k: BarButton.Kind) -> String {
        switch k { case .upper: t.localizedUppercase; case .lower: t.localizedLowercase; case .title: t.localizedCapitalized; default: t }
    }
    static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "-._~").union(.alphanumerics).intersection(CharacterSet(charactersIn: "\u{0}"..."\u{7f}"))) ?? ""
    }
    static func address(_ template: String, _ text: String) -> URL? {
        var t = template.trimmingCharacters(in: .whitespaces)
        if !t.contains(":") { t = "https://" + t }
        return URL(string: t.replacingOccurrences(of: "{text}", with: escape(String(text.prefix(4000)))))
    }

    /// Hands over the selected text, copying it for a moment if the app wouldn't say, then puts the clipboard back.
    private func text(of s: Selection, _ then: @escaping (String) -> Void) {
        if let t = s.text { then(t); return }
        let saved = Clip.save(), count = NSPasteboard.general.changeCount
        Keys.command("c")
        func wait(_ left: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                if NSPasteboard.general.changeCount != count {
                    let t = NSPasteboard.general.string(forType: .string)
                    Clip.restore(saved)
                    if let t { then(t) }
                } else if left > 0 { wait(left - 1) }
            }
        }
        wait(15)
    }

    private func replace(_ t: String) {
        let saved = Clip.save()
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
        Keys.command("v")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Clip.restore(saved) }
    }
}

enum Clip {
    static func save() -> [NSPasteboardItem] {
        (NSPasteboard.general.pasteboardItems ?? []).map { old in
            let n = NSPasteboardItem()
            for t in old.types { if let d = old.data(forType: t) { n.setData(d, forType: t) } }
            return n
        }
    }
    static func restore(_ items: [NSPasteboardItem]) {
        NSPasteboard.general.clearContents()
        if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
    }
}

/// Answers the first click even though its window is never the active one.
final class FirstClickView<V: View>: NSHostingView<V> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

final class BarState: ObservableObject { @Published var nudge: CGFloat = 0 }

struct BarView: View {
    @ObservedObject var paint = Store.shared // redraws when the accent color changes
    let buttons: [BarButton]
    var words: [String] = []
    var above = true
    @ObservedObject var state: BarState
    var pick: (String) -> Void = { _ in }
    let run: (BarButton) -> Void
    static let top = RGB(0x24262C).color, bottom = RGB(0x060709).color
    @State var over: String?
    @State private var shown = false

    var body: some View {
        VStack(spacing: 0) {
            if !above { tip(up: true) }
            VStack(spacing: 0) {
                if !words.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(Array(words.enumerated()), id: \.element) { i, w in
                            if i > 0 { line }
                            part("word " + w, "Change to “\(w)”", { pick(w) }) { Text(w).font(.system(size: 13.5, weight: .semibold)) }
                        }
                    }
                    if !buttons.isEmpty { Rectangle().fill(.white.opacity(0.16)).frame(height: 1).frame(maxWidth: .infinity) }
                }
                HStack(spacing: 0) {
                    ForEach(Array(buttons.enumerated()), id: \.element.id) { i, b in
                        if i > 0 { line }
                        part(b.id, b.name, { run(b) }) {
                            if [.cut, .copy, .paste].contains(b.kind) { Text(b.name).font(.system(size: 13, weight: .medium)) }
                            else { Image(systemName: b.symbol).font(.system(size: 14, weight: .medium)) }
                        }
                    }
                }
            }
            .fixedSize()
            .background { ZStack(alignment: .top) { LinearGradient(colors: [Self.top, Self.bottom], startPoint: .top, endPoint: .bottom); LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom).frame(height: 17) } } // black glass, lit from above
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            if above { tip(up: false) }
        }
        .fixedSize().focusEffectDisabled()
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .padding(12)
        .scaleEffect(shown ? 1 : 0.8, anchor: above ? .bottom : .top).opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) { shown = true } }
    }
    private var line: some View { Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 18) }
    private func part(_ id: String, _ name: String, _ act: @escaping () -> Void, @ViewBuilder _ face: () -> some View) -> some View {
        Button(action: act) {
            face()
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 34)
                .background { if over == id { LinearGradient(colors: [Accent.now.fill.mix(.white, 0.16).color, Accent.now.fill.color], startPoint: .top, endPoint: .bottom) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name)
        .onHover { over = $0 ? id : (over == id ? nil : over) }
    }
    private func tip(up: Bool) -> some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: up ? 6 : 0)); p.addLine(to: CGPoint(x: 14, y: up ? 6 : 0)); p.addLine(to: CGPoint(x: 7, y: up ? 0 : 6)); p.closeSubpath()
        }
        .fill(up ? RGB(0x4A4D55).color : Self.bottom).frame(width: 14, height: 6).offset(x: state.nudge)
    }
}
