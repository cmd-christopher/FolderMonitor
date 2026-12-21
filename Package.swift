// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FolderMonitor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "FolderMonitorCore",
            targets: ["FolderMonitorCore"]
        ),
        .executable(
            name: "FolderMonitor",
            targets: ["FolderMonitorApp"]
        )
    ],
    targets: [
        .target(
            name: "FolderMonitorCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("CoreServices"),
                .linkedFramework("PDFKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "FolderMonitorApp",
            dependencies: ["FolderMonitorCore"],
            linkerSettings: [
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "FolderMonitorCoreTests",
            dependencies: ["FolderMonitorCore"]
        )
    ]
)
