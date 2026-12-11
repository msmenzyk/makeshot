// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MakeShot",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "MakeShot",
            path: "Sources/MakeShot",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(
            name: "MakeShotTests",
            dependencies: ["MakeShot"],
            path: "Tests/MakeShotTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
