// swift-tools-version: 6.0
import PackageDescription

// Swift 5 mode until the parser is made fully Sendable-clean (see Swift 6 commit).
let swiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .enableUpcomingFeature("BareSlashRegexLiterals"),
]

let package = Package(
    name: "CmTraceParser",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CmTraceParser", targets: ["CmTraceParser"])
    ],
    targets: [
        .target(
            name: "CmTraceParser",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "CmTraceParserTests",
            dependencies: ["CmTraceParser"],
            swiftSettings: swiftSettings
        ),
    ]
)
