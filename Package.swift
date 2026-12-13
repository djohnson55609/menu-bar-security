// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MenuBarSecurityMonitor",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "MenuBarSecurityMonitor",
            path: "Sources/MenuBarSecurityMonitor"
        ),
        .testTarget(
            name: "MenuBarSecurityMonitorTests",
            dependencies: ["MenuBarSecurityMonitor"],
            path: "Tests/MenuBarSecurityMonitorTests"
        )
    ]
)
