import AppKit
import CPriv

/// One connection: which program, to where, and how much goes over it.
struct Link: Identifiable {
    enum State: Int { case stopped, open, starting, ending, waiting, closed }
    let id: String
    let app: AppRef, part: String, pid: pid_t
    /// Runs under this user, so Deskhand can cut it off.
    let mine: Bool
    let proto: String, local: String, address: String, port: Int
    var name: String?
    var state = State.open, down = 0.0, up = 0.0, total = 0.0, seen = Date(), tries = 0
    var rate: Double { down + up }
    var where_: String { name ?? address }
    var stateText: String {
        switch state {
        case .stopped: tries > 1 ? "Stopped ×\(tries)" : "Stopped"
        case .open: "Open"; case .starting: "Connecting"; case .ending: "Closing"; case .waiting: "Waiting"; case .closed: "Closed"
        }
    }
    static let services: [Int: String] = [20: "FTP", 21: "FTP", 22: "SSH", 25: "Mail", 53: "DNS", 67: "DHCP", 68: "DHCP", 80: "HTTP", 123: "Time", 137: "NetBIOS", 138: "NetBIOS", 143: "Mail", 443: "HTTPS", 445: "Files", 465: "Mail", 548: "Files", 587: "Mail", 853: "DNS",
                                          993: "Mail", 995: "Mail", 1900: "Discovery", 3389: "Remote desktop", 3478: "Calls", 5222: "Chat", 5223: "Apple push", 5228: "Google push", 5353: "Discovery", 5900: "Screen sharing", 8080: "HTTP", 8443: "HTTPS"]
    var portText: String { port == 0 ? "" : Self.services[port].map { "\(port) \($0)" } ?? "\(port)" }
}

/// Every connection on this Mac, read from the same `nettop` lines as the totals per app.
enum Links {
    /// `inside` is a connection that never leaves this Mac.
    struct Row: Equatable { let proto: String, local: String, address: String, port: Int, state: String, down: Double, up: Double; var inside = false }

    /// "tcp4 10.0.0.2:51234<->1.2.3.4:443,Established,5120,900,"
    static func parse(_ line: String) -> Row? {
        let c = line.split(separator: ",", omittingEmptySubsequences: false)
        guard c.count >= 4, let gap = c[0].firstIndex(of: " "), let arrow = c[0].range(of: "<->"), gap < arrow.lowerBound, let down = c[1] == "Listen" ? 0 : Double(c[2]), let up = c[1] == "Listen" ? 0 : Double(c[3]) else { return nil }
        let kind = String(c[0][..<gap])
        guard ["tcp4", "tcp6", "udp4", "udp6", "quic4", "quic6"].contains(kind) else { return nil }
        let six = kind.hasSuffix("6"), far = split(c[0][arrow.upperBound...], six)
        return Row(proto: String(kind.dropLast()).uppercased(), local: String(c[0][c[0].index(after: gap)..<arrow.lowerBound]), address: far.0, port: far.1, state: String(c[1]), down: down, up: up, inside: c[0].contains("%lo0") || far.0.hasPrefix("127.") || far.0 == "::1" || far.0 == "localhost")
    }
    /// The address and the port. Version 6 addresses are full of colons, so there the port comes after a dot.
    static func split(_ s: Substring, _ six: Bool) -> (String, Int) {
        guard let i = s.lastIndex(of: six ? "." : ":") else { return (String(s), 0) }
        let host = s[..<i].split(separator: "%", omittingEmptySubsequences: false).first.map(String.init) ?? "*"
        return (host, Int(s[s.index(after: i)...]) ?? 0)
    }
    static func state(_ r: Row) -> Link.State {
        if r.address == "*" || r.state == "Listen" { return .waiting }
        switch r.state {
        case "", "Established": return .open
        case "SynSent", "SynReceived": return .starting
        case "Closed": return .closed
        default: return .ending
        }
    }
    /// An address as macOS hands it over with a new connection.
    static func read(_ a: Data) -> (String, Int)? {
        let b = [UInt8](a)
        guard b.count >= 8 else { return nil }
        let port = Int(b[2]) << 8 | Int(b[3])
        if b[1] == UInt8(AF_INET) { return (b[4..<8].map(String.init).joined(separator: "."), port) }
        guard b[1] == UInt8(AF_INET6), b.count >= 24 else { return nil }
        var raw = Array(b[8..<24]), out = [CChar](repeating: 0, count: 64)
        return inet_ntop(AF_INET6, &raw, &out, 64) != nil ? (String(cString: out), port) : nil
    }
    static func isLocal(_ a: String) -> Bool { a == "*" || a.hasPrefix("fe80") || a.hasPrefix("ff") || a.hasPrefix("224.") || a.hasPrefix("239.") || a == "255.255.255.255" }
}

/// Names for addresses, asked from the Mac's own name server. Each one is asked once.
final class HostNames {
    static let shared = HostNames()
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .utility; return q }()
    private var known: [String: String?] = [:]
    /// Main thread only.
    func name(_ a: String) -> String? {
        if let k = known[a] { return k }
        guard !Links.isLocal(a), Store.shared.now.netNames else { return nil }
        if known.count > 3000 { known = [:] }
        known[a] = .some(nil)
        queue.addOperation {
            var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
            hints.ai_flags = AI_NUMERICHOST
            guard getaddrinfo(a, nil, &hints, &list) == 0, let i = list else { return }
            defer { freeaddrinfo(list) }
            var out = [CChar](repeating: 0, count: 1025)
            guard getnameinfo(i.pointee.ai_addr, i.pointee.ai_addrlen, &out, 1025, nil, 0, NI_NAMEREQD) == 0 else { return }
            let n = String(cString: out)
            DispatchQueue.main.async { self.known[a] = n }
        }
        return nil
    }
}

/// Which program a process is, for the list.
struct Owner { let app: AppRef, part: String, mine: Bool }
extension Owner {
    static func of(_ pid: pid_t, name: String) -> Owner {
        let path = Firewall.path(pid), own = path.isEmpty ? name : (path as NSString).lastPathComponent
        var info = proc_bsdshortinfo()
        let mine = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0 && info.pbsi_uid == getuid()
        for p in [dh_responsible(pid), pid] {
            let x = p == pid ? path : Firewall.path(p)
            if let r = x.range(of: ".app/") { let a = AppRef(url: URL(fileURLWithPath: String(x[..<r.lowerBound]) + ".app")); return Owner(app: a, part: own == a.name ? "" : own, mine: mine) }
        }
        return Owner(app: AppRef(name: own, path: path, bundleID: ""), part: "", mine: mine && !path.isEmpty)
    }
}
