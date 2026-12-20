// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pinger",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PingerCore", targets: ["PingerCore"]),
        .executable(name: "PingerApp", targets: ["PingerApp"]),
    ],
    dependencies: [
        // Sparkle 2: self-updates for apps distributed outside the Mac App Store.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .target(
            name: "PingerCore",
            path: "Sources/PingerCore"
        ),
        .executableTarget(
            name: "PingerApp",
            dependencies: [
                "PingerCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/PingerApp"
        ),
        .testTarget(
            name: "PingerCoreTests",
            dependencies: ["PingerCore"],
            path: "Tests/PingerCoreTests"
        ),
    ]
)
