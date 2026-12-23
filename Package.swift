// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Cloudy",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "CloudyCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Cloudy",
            dependencies: ["CloudyCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(
            name: "CloudyCoreTests",
            dependencies: ["CloudyCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
