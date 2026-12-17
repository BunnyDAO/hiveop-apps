// swift-tools-version:6.0
// HiveOp Computer Helper (ADR-0062): the only process that holds the Mac's
// Screen Recording / Accessibility grants. It decides nothing; the managed
// bridge asks, it answers.
import PackageDescription

let package = Package(
    name: "HiveOpComputerHelper",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "HiveOp Computer Helper", targets: ["HiveOpComputerHelper"])],
    targets: [
        .target(name: "HelperCore"),
        .executableTarget(name: "HiveOpComputerHelper", dependencies: ["HelperCore"]),
        .testTarget(name: "HelperCoreTests", dependencies: ["HelperCore"]),
    ]
)
