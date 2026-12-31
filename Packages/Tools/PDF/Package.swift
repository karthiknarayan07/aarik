// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PDFTool",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "PDFTool", targets: ["PDFTool"])],
    dependencies: [.package(path: "../../Core")],
    targets: [
        .target(
            name: "PDFTool",
            dependencies: [
                .product(name: "AppCore", package: "Core"),
                .product(name: "MediaEngine", package: "Core"),
            ]),
        .testTarget(name: "PDFToolTests", dependencies: ["PDFTool"]),
    ]
)
