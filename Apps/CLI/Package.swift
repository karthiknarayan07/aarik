// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StudioCLI",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "studiocli", targets: ["StudioCLI"])
    ],
    dependencies: [
        .package(path: "../../Packages/Core"),
        .package(path: "../../Packages/Tools/PDF"),
        .package(path: "../../Packages/Tools/Audio"),
        .package(path: "../../Packages/Tools/Metadata"),
        .package(path: "../../Packages/Tools/FileLab"),
        .package(path: "../../Packages/Tools/Cleaner"),
    ],
    targets: [
        .target(
            name: "StudioCLIKit",
            dependencies: [
                .product(name: "AppCore", package: "Core"),
                .product(name: "MediaEngine", package: "Core"),
                .product(name: "PDFTool", package: "PDF"),
                .product(name: "AudioTool", package: "Audio"),
                .product(name: "MetadataTool", package: "Metadata"),
                .product(name: "FileLabTool", package: "FileLab"),
                .product(name: "CleanerTool", package: "Cleaner"),
            ]),
        .executableTarget(
            name: "StudioCLI",
            dependencies: ["StudioCLIKit"]),
        .testTarget(
            name: "StudioCLITests",
            dependencies: [
                "StudioCLIKit",
                .product(name: "AppCore", package: "Core"),
                .product(name: "PDFTool", package: "PDF"),
                .product(name: "FileLabTool", package: "FileLab"),
            ]),
    ]
)
