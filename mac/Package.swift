// swift-tools-version: 6.2
import PackageDescription

// SnakeKit: talks to the routing helper (snaked) and holds the data
// types. No UI, so the iPhone app can use it too.
// Snake: the Mac app (SwiftUI, macOS 26).
let package = Package(
    name: "Snake",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "SnakeKit", targets: ["SnakeKit"]),
        .executable(name: "Snake", targets: ["Snake"]),
    ],
    targets: [
        .target(name: "SnakeKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Snake", dependencies: ["SnakeKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "SnakeKitTests",
            dependencies: ["SnakeKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
