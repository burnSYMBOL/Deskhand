import AppKit
import Combine

/// An app the user put on one of the lists.
struct AppRef: Codable, Hashable, Identifiable {
    var name: String
    var path: String
    var bundleID: String
    var id: String { bundleID.isEmpty ? path : bundleID }

    /// Whether this is the app with that bundle ID or at that place.
    func matches(id b: String?, path p: String?) -> Bool { b != nil && id == b || p != nil && path == p }
    init(name: String, path: String, bundleID: String) { self.name = name; self.path = path; self.bundleID = bundleID }

    init(url: URL) {
        let b = Bundle(url: url)
        path = url.path
        bundleID = b?.bundleIdentifier ?? ""
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    init?(running a: NSRunningApplication) {
        guard let u = a.bundleURL ?? a.executableURL else { return nil }
        self.init(name: a.localizedName ?? u.deletingPathExtension().lastPathComponent, path: u.path, bundleID: a.bundleIdentifier ?? "")
    }

    var icon: NSImage { IconCache.icon(path) }
    var isInstalled: Bool { FileManager.default.fileExists(atPath: path) }
}

enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()
    static func icon(_ path: String) -> NSImage {
        if let i = cache.object(forKey: path as NSString) { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: 64, height: 64)
        cache.setObject(i, forKey: path as NSString)
        return i
    }
}

struct BarButton: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case cut, copy, paste, link, url, define, speak, upper, lower, title, shortcut
    }
    var id = UUID().uuidString
    var kind: Kind
    var name: String
    var symbol: String
    /// The web address (with {text} in it) or the name of the shortcut.
    var value = ""
    var on = true
    var custom = false

    static let builtIn: [BarButton] = [
        .init(id: "cut", kind: .cut, name: "Cut", symbol: "scissors"),
        .init(id: "copy", kind: .copy, name: "Copy", symbol: "doc.on.doc"),
        .init(id: "paste", kind: .paste, name: "Paste", symbol: "doc.on.clipboard"),
        .init(id: "link", kind: .link, name: "Open link", symbol: "link"),
        .init(id: "search", kind: .url, name: "Search the web", symbol: "magnifyingglass", value: "https://www.google.com/search?q={text}"),
        .init(id: "translate", kind: .url, name: "Translate", symbol: "character.bubble", value: "https://translate.google.com/?sl=auto&tl=en&op=translate&text={text}"),
        .init(id: "define", kind: .define, name: "Look up in Dictionary", symbol: "character.book.closed", on: false),
        .init(id: "speak", kind: .speak, name: "Read aloud", symbol: "speaker.wave.2", on: false),
        .init(id: "maps", kind: .url, name: "Show on a map", symbol: "map", value: "https://maps.apple.com/?q={text}", on: false),
        .init(id: "wiki", kind: .url, name: "Wikipedia", symbol: "books.vertical", value: "https://en.wikipedia.org/w/index.php?search={text}", on: false),
        .init(id: "upper", kind: .upper, name: "UPPER CASE", symbol: "textformat.size.larger", on: false),
        .init(id: "lower", kind: .lower, name: "lower case", symbol: "textformat.size.smaller", on: false),
        .init(id: "title", kind: .title, name: "Title Case", symbol: "textformat", on: false),
    ]
}

struct Prefs: Codable, Equatable {
    // Windows
    var snapOn = true
    var swipeOn = true
    var dragOn = true
    var hotkeysOn = true
    var lead = HotKeys.firstLead // the keys that start every shortcut
    var keys: [String: Combo] = [:] // the ones the user changed, by action
    var seamKey = HeldKey.option // held: size just one window
    var snapSkips: [AppRef] = [] // apps whose windows are left alone
    var pickerOn = true
    var seamOn = true
    var gap = 6.0
    var downMinimizes = false
    // Mouse
    var mouseOn = true
    var magicMouse = true
    var smoothOn = false
    var pointerSpeed = 1.0 // times what macOS would do
    // Text bar
    var barOn = true
    var barKeyboard = false
    var barSpell = true
    var barButtons = BarButton.builtIn
    var barSkips: [AppRef] = []
    // Mission Control
    var mcOn = true
    var mcXQuits = false
    var mcShowQuit = true
    var mcKey = HeldKey.option // held: the x does the other thing
    // Quit on close
    var quitOn = true
    var quitOnlyListed = false
    var quitNever: [AppRef] = []
    var quitOnly: [AppRef] = []
    // Internet
    var netOn = true
    var netNames = true // look up names for addresses in the list of connections
    var netStays = true // keep blocking while Deskhand is closed
    var blocked: [AppRef] = []
    var askOn = false // hold a new app back until the user says yes
    var askKnown: [String] = [] // where the programs are that were answered for, or were here before
    var logOn = false
    var passes: [Pass] = [] // blocked apps that may go online for a while
    var closeQuits = false // closing the window ends Deskhand too
    // Menu bar
    var blackBar = false
    var blackRound = false
    var blackNotchOnly = false
    var menuCalendar = true // the month at the top of Deskhand's own menu
    var calendarOn = false // the day on Deskhand's button in the menu bar
    var calendarText = false // "Mon Dec 28" instead of the little page
    var calendarWeeks = false
    // Layouts
    var layouts: [Layout] = []
    var layoutsOpen = true // open apps that are closed
    var homes: [Home] = [] // apps that always open in the same place
    // Keep awake. Whether it is on is kept apart from the settings, see Awake.remember.
    var awakeMinutes = 0 // 0 is until it is turned off
    var awakeScreen = true
    var awakeIcon = false // the cup also while the Mac may sleep; while it is kept awake the cup is always there
    var awakeApps: [AppRef] = [] // awake while one of these is open
    // Extra bright
    var brightOn = false
    var brightLevel = Bright.most // times what a color was before
    var brightBattery = true // also without the charger
    // Battery
    var batteryIcon = true // in the menu bar, with the percentage; only on Macs with a battery
    var batteryUse = false // keep track of which apps use it, on this Mac only
    var limitOn = false
    var limit = 80
    var hogOn = false // say when an app suddenly uses much more of the battery than it usually does
    var lowOn = false // Low Power Mode by itself at this percentage, until the charger is back
    var lowAt = 30
    // Night light
    var nightOn = false
    var nightStrong = 0.5, nightColor = 0.3 // how much of it, and from yellow (0) to red (1)
    var nightTimed = false
    var nightFrom = 21 * 60, nightTo = 7 * 60 // minutes after midnight
    // Sound
    var volumes: [AppVolume] = [] // apps that are quieter than the rest
    var soundOn = false // every output goes back to its own volume
    // Camera and microphone
    var spyOn = false // say which app starts using them
    // Data
    var dataOn = false // count what each app downloads and uploads
    // Startup
    var startNews = true // say when something new starts by itself
    // General
    var accent = Accent.first
    var menuIcon = true
    var welcomed = false
    var importsOffered = false
}

final class Store: ObservableObject {
    static let shared = Store()
    static var defaults = UserDefaults.standard
    private let key = "prefs"
    private let lock = NSLock()
    private var copy = Prefs()

    @Published var p = Prefs() {
        didSet {
            guard p != oldValue else { return }
            lock.lock(); copy = p; lock.unlock()
            save()
            changed.send(oldValue)
        }
    }
    /// Sent after a change, with the settings as they were before.
    let changed = PassthroughSubject<Prefs, Never>()

    /// A copy that any thread may read.
    var now: Prefs { lock.lock(); defer { lock.unlock() }; return copy }

    private init() {
        var first = Prefs()
        if let d = Self.defaults.data(forKey: key) { if let old = Self.read(d) { first = old } else { Self.defaults.set(d, forKey: "prefs.broken") } } // kept, so nothing is lost for good
        // New versions may add buttons: put them after the ones already there.
        for b in BarButton.builtIn where !first.barButtons.contains(where: { $0.id == b.id }) { first.barButtons.append(b) }
        p = first; copy = first
    }

    /// Settings saved by an older version lack newer keys, so lay them over the defaults.
    static func read(_ data: Data) -> Prefs? {
        guard let base = try? JSONEncoder().encode(Prefs()),
              var all = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
              let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        all.merge(old) { _, o in o }
        guard let merged = try? JSONSerialization.data(withJSONObject: all) else { return nil }
        return try? JSONDecoder().decode(Prefs.self, from: merged)
    }

    /// For the background copy, which has to see what Deskhand saved.
    func reload() {
        Self.defaults.synchronize()
        guard let d = Self.defaults.data(forKey: key), let new = Self.read(d) else { return }
        lock.lock(); copy = new; lock.unlock()
    }

    private func save() {
        if Role.window { return } // the main program keeps the settings
        if let d = try? JSONEncoder().encode(p) { Self.defaults.set(d, forKey: key) }
    }
}
