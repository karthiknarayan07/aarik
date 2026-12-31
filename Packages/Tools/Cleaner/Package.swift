// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CleanerTool",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "CleanerTool", targets: ["CleanerTool"])],
    dependencies: [.package(path: "../../Core")],
    targets: [
        .target(
            name: "CleanerTool",
            dependencies: [
                .product(name: "AppCore", package: "Core"),
                .product(name: "MediaEngine", package: "Core"),
                .product(name: "LocalLibrary", package: "Core"),
                .product(name: "PhotosLibrary", package: "Core"),
            ]),
        .testTarget(
            name: "CleanerToolTests",
            dependencies: [
                "CleanerTool",
                .product(name: "AppCore", package: "Core"),
                .product(name: "PhotosLibrary", package: "Core"),
                .product(name: "MediaTestSupport", package: "Core"),
            ]),
    ]
)
