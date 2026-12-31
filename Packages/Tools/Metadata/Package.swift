// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MetadataTool",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "MetadataTool", targets: ["MetadataTool"])],
    dependencies: [.package(path: "../../Core")],
    targets: [
        .target(
            name: "MetadataTool",
            dependencies: [
                .product(name: "AppCore", package: "Core"),
                .product(name: "MediaEngine", package: "Core"),
                .product(name: "Assistant", package: "Core"),
            ]),
        .testTarget(
            name: "MetadataToolTests",
            dependencies: [
                "MetadataTool",
                .product(name: "AppCore", package: "Core"),
                .product(name: "Assistant", package: "Core"),
                .product(name: "MediaTestSupport", package: "Core"),
            ]),
    ]
)
