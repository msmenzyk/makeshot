// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SuperShot",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "SuperShot",
            path: "Sources/SuperShot",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(
            name: "SuperShotTests",
            dependencies: ["SuperShot"],
            path: "Tests/SuperShotTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
