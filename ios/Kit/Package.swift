// swift-tools-version: 6.2
import Foundation
import PackageDescription

// SnakeMobile: what the iPhone app and its tunnel extension share.
//
// The routing core is Go code from the private snake-core repository,
// built into Frameworks/Mobile.xcframework by ../scripts/build-core.sh.
// Without that file the package still builds: the app then edits the
// configuration by itself and cannot route (CoreBridge.swift).
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let hasCore = FileManager.default.fileExists(
    atPath: here.appendingPathComponent("Frameworks/Mobile.xcframework").path)

var mobileDependencies: [Target.Dependency] = [
    .product(name: "SnakeKit", package: "mac"),
    "CSnakeSystem",
    "SnakeFocus",
]
var targets: [Target] = [
    // The system's resolver list, which only C can ask for.
    .target(name: "CSnakeSystem", linkerSettings: [.linkedLibrary("resolv")]),
    // What the Focus filter's extension needs, without the core.
    .target(
        name: "SnakeFocus",
        dependencies: [.product(name: "SnakeKit", package: "mac")],
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
        name: "SnakeMobileTests",
        dependencies: ["SnakeMobile"],
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
]
if hasCore {
    targets.append(.binaryTarget(name: "Mobile", path: "Frameworks/Mobile.xcframework"))
    mobileDependencies.append("Mobile")
}
targets.append(.target(
    name: "SnakeMobile",
    dependencies: mobileDependencies,
    swiftSettings: [.swiftLanguageMode(.v5)]
))

let package = Package(
    name: "SnakeMobile",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "SnakeMobile", targets: ["SnakeMobile"]),
        .library(name: "SnakeFocus", targets: ["SnakeFocus"]),
    ],
    dependencies: [.package(path: "../../mac")],
    targets: targets
)
