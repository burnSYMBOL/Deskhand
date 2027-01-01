import Foundation
import IOKit

/// The batteries of what is connected by Bluetooth. Read only when somebody looks: when the battery menu opens or the page shows.
enum Bluetooth {
    struct Device: Identifiable, Equatable {
        var name: String, kind = "", parts: [Part]; var id: String { name }
        struct Part: Equatable { var name: String, percent: Int }
        var text: String { parts.map { $0.name.isEmpty ? "\($0.percent)%" : "\($0.name) \($0.percent)%" }.joined(separator: ", ") }
        var least: Int { parts.filter { $0.name != "Case" }.map(\.percent).min() ?? parts.first?.percent ?? 0 }
        var symbol: String {
            let k = (kind + " " + name).lowercased()
            return k.contains("airpods max") ? "airpodsmax" : k.contains("airpods pro") ? "airpodspro" : k.contains("airpods") ? "airpods" : k.contains("keyboard") ? "keyboard" : k.contains("trackpad") ? "rectangle.and.hand.point.up.left" : k.contains("mouse") ? "computermouse"
                : k.contains("headphone") || k.contains("headset") ? "headphones" : k.contains("speaker") ? "hifispeaker" : k.contains("gamepad") || k.contains("controller") ? "gamecontroller" : k.contains("phone") ? "iphone" : "dot.radiowaves.left.and.right"
        }
    }
    /// Takes a fifth of a second, so never on the main thread.
    static func read() -> [Device] {
        let t = Process(), out = Pipe(); t.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler"); t.arguments = ["SPBluetoothDataType", "-json"]; t.standardOutput = out; t.standardError = FileHandle.nullDevice; t.standardInput = FileHandle.nullDevice
        guard (try? t.run()) != nil else { return hid() }; let d = out.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit(); return merge(parse(d), hid())
    }
    static func merge(_ a: [Device], _ b: [Device]) -> [Device] { (a.filter { !$0.parts.isEmpty } + b.filter { x in !a.contains { $0.name == x.name && !$0.parts.isEmpty } }).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
    static func parse(_ d: Data) -> [Device] {
        guard let all = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return all.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }.flatMap { $0 }.compactMap { name, v in
            guard let v = v as? [String: Any] else { return nil }
            let p: [Device.Part] = [("", "Main"), ("Left", "Left"), ("Right", "Right"), ("Case", "Case")].compactMap { n, k in ((v["device_batteryLevel" + k] as? String).flatMap { Int($0.filter(\.isNumber)) }).map { .init(name: n, percent: $0) } }
            return Device(name: name, kind: v["device_minorType"] as? String ?? "", parts: p)
        }
    }
    /// Keyboards, mice and trackpads tell macOS themselves, also ones with a receiver of their own.
    private static func hid() -> [Device] {
        var it: io_iterator_t = 0, l: [Device] = []; guard IOServiceGetMatchingServices(0, IOServiceMatching("IOHIDDevice"), &it) == KERN_SUCCESS else { return [] }; defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }; func v(_ k: String) -> Any? { IORegistryEntrySearchCFProperty(s, kIOServicePlane, k as CFString, nil, IOOptionBits(kIORegistryIterateRecursively)) }
            if let p = v("BatteryPercent") as? Int, p > 0, p <= 100, let n = v("Product") as? String, !l.contains(where: { $0.name == n }) { l.append(Device(name: n, parts: [.init(name: "", percent: p)])) }
        }
        return l
    }
}
