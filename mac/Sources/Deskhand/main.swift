import AppKit

let args = CommandLine.arguments
if args.contains("--checks") || args.contains("--shots") || args.contains("--live") { Store.defaults = UserDefaults(suiteName: "deskhand.checks")!; Store.defaults.removePersistentDomain(forName: "deskhand.checks") }
if args.contains("--guard") { Guard.run() }
let app = NSApplication.shared
if args.contains("--checks") { Checks.run() }
if let i = args.firstIndex(of: "--shots") { Shots.run(to: args.count > i + 1 ? args[i + 1] : ".") }
if let i = args.firstIndex(of: "--live") { LiveChecks.run(args.count > i + 1 ? args[i + 1] : "all") }
app.delegate = AppDelegate.shared
if Role.window { AppDelegate.shared.startWindow(); app.run(); exit(0) }
app.setActivationPolicy(.accessory)
app.run()
