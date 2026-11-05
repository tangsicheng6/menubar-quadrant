// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MenubarQuadrant",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "QuadrantCore",
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "QuadrantApp", dependencies: ["QuadrantCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "QuadrantTests", dependencies: ["QuadrantCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
