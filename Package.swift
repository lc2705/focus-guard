// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FocusGuard",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "FocusGuardCore", targets: ["FocusGuardCore"]),
        .executable(name: "FocusGuard", targets: ["FocusGuardApp"])
    ],
    targets: [
        .target(
            name: "FocusGuardCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "FocusGuardApp",
            dependencies: ["FocusGuardCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "FocusGuardSelfTest",
            dependencies: ["FocusGuardCore"]
        )
    ]
)
