// swift-tools-version: 6.2
import PackageDescription

// SnakeKit: talks to the routing helper (snaked) and holds the data
// types, and the views that the Mac and iPhone apps share.
// SnakeFlows: what the Mac app's network extension (Extension/, built by
// Xcode only) does with a connection.
// SnakeGlance: the copy of the state that the widgets show; the only
// part of this package the widget extensions use.
// Snake: the Mac app (SwiftUI, macOS 26).
let package = Package(
    name: "Snake",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "SnakeKit", targets: ["SnakeKit"]),
        .library(name: "SnakeGlance", targets: ["SnakeGlance"]),
        .library(name: "SnakeFlows", targets: ["SnakeFlows"]),
        .executable(name: "Snake", targets: ["Snake"]),
    ],
    targets: [
        .target(name: "SnakeGlance", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "SnakeKit", dependencies: ["SnakeGlance"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "SnakeFlows", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Snake", dependencies: ["SnakeKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SnakeGlanceTests", dependencies: ["SnakeGlance"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SnakeFlowsTests", dependencies: ["SnakeFlows"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "SnakeKitTests",
            dependencies: ["SnakeKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
