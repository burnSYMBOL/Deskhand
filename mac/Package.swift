// swift-tools-version:5.10
import PackageDescription
let package = Package(
    name: "Deskhand",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CPriv", cSettings: [.unsafeFlags(["-fblocks"])],
                linkerSettings: [.linkedFramework("ApplicationServices"), .linkedFramework("IOKit")]),
        .executableTarget(name: "Power", cSettings: [.unsafeFlags(["-fblocks"])], linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .executableTarget(name: "Deskhand", dependencies: ["CPriv"],
                          linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("ServiceManagement")]),
    ]
)
