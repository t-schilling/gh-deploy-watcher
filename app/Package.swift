// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "GhDeployWatcher",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WatcherCore", targets: ["WatcherCore"]),
        .executable(name: "WatcherChecks", targets: ["WatcherChecks"]),
        .executable(name: "GhDeployWatcher", targets: ["GhDeployWatcher"]),
    ],
    targets: [
        .target(name: "WatcherCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "WatcherChecks", dependencies: ["WatcherCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "GhDeployWatcher", dependencies: ["WatcherCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
