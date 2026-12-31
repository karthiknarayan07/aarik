// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FileLabTool",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "FileLabTool", targets: ["FileLabTool"])],
    dependencies: [.package(path: "../../Core")],
    targets: [
        .target(
            name: "FileLabTool",
            dependencies: [
                .product(name: "AppCore", package: "Core"),
                .product(name: "MediaEngine", package: "Core"),
            ]),
        .testTarget(
            name: "FileLabToolTests",
            dependencies: [
                "FileLabTool",
                .product(name: "AppCore", package: "Core"),
            ]),
    ]
)
