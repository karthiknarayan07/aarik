// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AudioTool",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "AudioTool", targets: ["AudioTool"])],
    dependencies: [.package(path: "../../Core")],
    targets: [
        .target(
            name: "AudioTool",
            dependencies: [
                .product(name: "AppCore", package: "Core"),
                .product(name: "Assistant", package: "Core"),
            ]),
        .testTarget(
            name: "AudioToolTests",
            dependencies: [
                "AudioTool",
                .product(name: "AppCore", package: "Core"),
                .product(name: "Assistant", package: "Core"),
            ]),
    ]
)
