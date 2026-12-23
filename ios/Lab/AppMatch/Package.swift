// swift-tools-version: 6.2
import PackageDescription

// What the test app's four parts share: the notes the filter's helper
// writes, reading them, and matching them with the tunnel's packets.
// Plain Swift, so its tests also run on Linux.
let package = Package(
    name: "AppMatch",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "AppMatch", targets: ["AppMatch"])],
    targets: [
        .target(name: "AppMatch", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AppMatchTests", dependencies: ["AppMatch"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
