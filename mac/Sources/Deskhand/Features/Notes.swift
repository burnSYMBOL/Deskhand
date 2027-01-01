import SwiftUI

/// Small notes in the corner of the screen that go away by themselves. They never take the keyboard. Main thread only.
final class Notes: ObservableObject {
    static let shared = Notes()
    struct Note: Identifiable, Equatable {
        let id: String; var symbol = "info.circle", path = "", title: String, text: String, button: String? = nil, act: () -> Void = {}
        static func == (a: Note, b: Note) -> Bool { a.id == b.id && a.title == b.title && a.text == b.text }
    }
    @Published private(set) var list: [Note] = []
    private var panel: NSPanel?
    /// One with the same id takes the place of the one before.
    func show(_ n: Note, for seconds: Double = 8) {
        list.removeAll { $0.id == n.id }; list = Array(([n] + list).prefix(3)); draw()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in if self?.list.contains(n) == true { self?.close(n.id) } }
    }
    func close(_ id: String) { list.removeAll { $0.id == id }; draw() }
    private func draw() {
        guard !list.isEmpty else { panel?.orderOut(nil); panel = nil; return }
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = Clicks(rootView: NoteCards()); panel = p
        }
        DispatchQueue.main.async { [self] in
            guard let p = panel, let v = p.contentView, let s = NSScreen.main else { return }; let z = v.fittingSize, above = Ask.shared.height
            p.setFrame(NSRect(x: s.visibleFrame.maxX - z.width - 14, y: s.visibleFrame.maxY - z.height - 14 - (above > 0 ? above + 10 : 0), width: z.width, height: z.height), display: true); p.orderFrontRegardless()
        }
    }
    private final class Clicks: NSHostingView<NoteCards> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }
    func fake(_ l: [Note]) { list = l }
}

struct NoteCards: View {
    @ObservedObject var notes = Notes.shared
    @ObservedObject var paint = Store.shared
    var body: some View {
        VStack(spacing: 8) {
            ForEach(notes.list) { n in
                HStack(alignment: .top, spacing: 12) {
                    if n.path.isEmpty { Image(systemName: n.symbol).font(.system(size: 20)).foregroundStyle(Color.brand).frame(width: 34, height: 34) } else { Image(nsImage: IconCache.icon(n.path)).resizable().frame(width: 34, height: 34) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(n.title).font(.system(size: 13.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        if !n.text.isEmpty { Text(n.text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        if let b = n.button { Button(b) { n.act(); notes.close(n.id) }.buttonStyle(CardButton(main: false)).padding(.top, 5) }
                    }
                    Spacer(minLength: 0)
                    Button { notes.close(n.id) } label: { Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: 20, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close")
                }
                .padding(13).frame(width: 340)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.line))
            }
        }
    }
}
