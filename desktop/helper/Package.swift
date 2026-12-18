// swift-tools-version:6.0
// HiveOp Computer Helper (ADR-0062): the only process that holds the Mac's
// Screen Recording / Accessibility grants. It decides nothing; the managed
// bridge asks, it answers.
import PackageDescription

let package = Package(
    name: "HiveOpComputerHelper",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "HiveOp Computer Helper", targets: ["HiveOpComputerHelper"]),
        .executable(name: "HiveOp Listener", targets: ["HiveOpListener"]),
    ],
    targets: [
        .target(name: "HelperCore"),
        .executableTarget(name: "HiveOpComputerHelper", dependencies: ["HelperCore"]),
        // The wake cue (owner 2026-12-18). Its own binary with an embedded Info.plist (speech and
        // mic usage strings), so the Computer Helper's identity and grants never change.
        .executableTarget(
            name: "HiveOpListener",
            dependencies: ["HelperCore"],
            exclude: ["Info.plist"],
            // Speech callbacks hop to the main queue by hand; Swift 5 checking keeps that simple.
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "Sources/HiveOpListener/Info.plist"])]
        ),
        .testTarget(name: "HelperCoreTests", dependencies: ["HelperCore"]),
    ]
)
