// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CmTraceParser",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CmTraceParser", targets: ["CmTraceParser"])
    ],
    targets: [
        .target(name: "CmTraceParser"),
        .testTarget(
            name: "CmTraceParserTests",
            dependencies: ["CmTraceParser"]
        ),
    ]
)
