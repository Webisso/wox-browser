// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "WoxBrowser",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "WoxBrowser", swiftSettings: settings),
        .testTarget(name: "WoxBrowserTests", dependencies: ["WoxBrowser"], swiftSettings: settings),
    ]
)
