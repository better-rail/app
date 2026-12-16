// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BetterRailKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .watchOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "BetterRailKit", targets: ["BetterRailKit"]),
        .library(name: "BetterRailActivity", targets: ["BetterRailActivity"]),
        .library(name: "BetterRailAlarm", targets: ["BetterRailAlarm"]),
        .library(name: "BetterRailUI", targets: ["BetterRailUI"]),
        .library(name: "BetterRailTracks", targets: ["BetterRailTracks"]),
        .library(name: "LegacyImport", targets: ["LegacyImport"]),
    ],
    targets: [
        // Foundation only: builds for iOS, watchOS and macOS, so `swift test` runs on the Mac
        .target(name: "BetterRailKit", resources: [.process("Resources")]),
        .target(name: "BetterRailActivity", dependencies: ["BetterRailKit"]),
        .target(name: "BetterRailAlarm", dependencies: ["BetterRailKit"]),
        // Resources: the generated Localizable.xcstrings, shared by the app and every extension, and the bundled fonts
        .target(
            name: "BetterRailUI", dependencies: ["BetterRailKit"], resources: [.process("Resources"), .copy("Fonts")]
        ),
        .target(name: "LegacyImport", dependencies: ["BetterRailKit"]),
        // Foundation only; the OSM track network (~450 KB) lives apart so only the app bundles it, not the extensions
        .target(name: "BetterRailTracks", resources: [.copy("Resources/railway-network.json")]),
        .testTarget(name: "BetterRailKitTests", dependencies: ["BetterRailKit"], resources: [.copy("Fixtures")]),
        .testTarget(name: "BetterRailActivityTests", dependencies: ["BetterRailActivity"], resources: [.copy("Fixtures")]),
        .testTarget(name: "BetterRailAlarmTests", dependencies: ["BetterRailAlarm"]),
        .testTarget(name: "BetterRailUITests", dependencies: ["BetterRailUI", "BetterRailKit"]),
        .testTarget(name: "BetterRailTracksTests", dependencies: ["BetterRailTracks"]),
        .testTarget(name: "LegacyImportTests", dependencies: ["LegacyImport"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
