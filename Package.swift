// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipRoll",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/SDWebImage/libwebp-Xcode.git", exact: "1.6.0"),
    ],
    targets: [
        .executableTarget(name: "ClipRoll", dependencies: [
            .product(name: "libwebp", package: "libwebp-Xcode"),
        ]),
        .testTarget(name: "ClipRollTests", dependencies: ["ClipRoll"]),
    ]
)
