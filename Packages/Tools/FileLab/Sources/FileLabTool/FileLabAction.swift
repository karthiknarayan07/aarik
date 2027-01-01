import AppCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

public struct FileLabTool: Tool {
    public init() {}

    public let id = "filelab"
    public let title = "File & Dev Lab"
    public let systemImage = "wrench.and.screwdriver.fill"

    public func accepts(_ input: MediaInput) -> Bool {
        if case .file = input { return true }
        return false
    }
}

public enum FileLabAction: String, CaseIterable, Identifiable, Sendable {
    case archive
    case qrStudio
    case checksum
    case devUtils = "dev-utils"
    case imageStudio = "image-studio"
    case batchResize = "batch-resize"
    case videoStoryboard = "video-storyboard"
    case videoCrop = "video-crop"
    case colorPalette = "color-palette"
    case photoCollage = "photo-collage"
    case watermarkFrame = "watermark-frame"
    case archivePeek = "archive-peek"
    case dataTable = "data-table"
    case checksumManifest = "checksum-manifest"
    case videoGIF = "video-gif"
    case videoTrim = "video-trim"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .archive: "Clean Archive & Vault"
        case .archivePeek: "Archive Peek & Extract"
        case .checksumManifest: "Folder Checksum Manifest"
        case .qrStudio: "QR & Barcode Studio"
        case .checksum: "Checksum & Verify"
        case .devUtils: "Text & Dev Utils"
        case .dataTable: "Data Table Studio"
        case .imageStudio: "Screenshot & Image Studio"
        case .batchResize: "Batch Resize & Crop"
        case .videoStoryboard: "Video Storyboard"
        case .videoCrop: "Video Crop & Watermark"
        case .videoGIF: "Video to GIF & APNG"
        case .videoTrim: "Video Trim & Split"
        case .colorPalette: "Palette & Asset Slicer"
        case .photoCollage: "Photo Collage Studio"
        case .watermarkFrame: "EXIF Frame & Watermark"
        }
    }

    public var systemImage: String {
        switch self {
        case .archive: "archivebox.fill"
        case .archivePeek: "doc.zipper"
        case .checksumManifest: "checkmark.seal.fill"
        case .qrStudio: "qrcode.viewfinder"
        case .checksum: "checkmark.shield.fill"
        case .devUtils: "chevron.left.forwardslash.chevron.right"
        case .dataTable: "tablecells.badge.ellipsis"
        case .imageStudio: "wand.and.stars.inverse"
        case .batchResize: "aspectratio"
        case .videoStoryboard: "film.stack"
        case .videoCrop: "crop"
        case .videoGIF: "photo.on.rectangle.angled"
        case .videoTrim: "scissors"
        case .colorPalette: "paintpalette.fill"
        case .photoCollage: "rectangle.grid.2x2.fill"
        case .watermarkFrame: "photo.artframe"
        }
    }

    public var tint: SidebarTint {
        switch self {
        case .archive: .indigo
        case .archivePeek: .indigo
        case .checksumManifest: .green
        case .qrStudio: .teal
        case .checksum: .green
        case .devUtils: .orange
        case .dataTable: .teal
        case .imageStudio: .purple
        case .batchResize: .blue
        case .videoStoryboard: .indigo
        case .videoCrop: .teal
        case .videoGIF: .pink
        case .videoTrim: .indigo
        case .colorPalette: .pink
        case .photoCollage: .orange
        case .watermarkFrame: .orange
        }
    }

    public var color: Color {
        if self == .batchResize { return .cyan }
        return switch tint {
        case .indigo: .indigo
        case .teal: .teal
        case .green: .green
        case .blue: .blue
        case .orange: .orange
        case .pink: .pink
        case .purple: .purple
        case .red: .red
        case .yellow: .yellow
        case .gray: .gray
        }
    }

    public var summary: String {
        switch self {
        case .archive: "Create clean .zip archives without .DS_Store clutter or password-encrypted .aar vaults"
        case .archivePeek: "Inspect .zip contents without extracting and selectively unpack files safely"
        case .checksumManifest: "Generate SHA-256/512 folder manifests and verify deliveries against tampering"
        case .qrStudio: "Generate crisp QR codes offline or decode QR and barcodes from images"
        case .checksum: "Compute streaming SHA-256 and SHA-512 checksums and verify against expected hashes"
        case .devUtils: "Offline JSON, Base64, URL, JWT & Timestamp tools"
        case .dataTable: "Inspect, filter, sort, profile & convert CSV, TSV and JSON tables offline"
        case .imageStudio: "Remove background, frame screenshots & blur redaction"
        case .batchResize: "Resize & crop images for web, social & thumbnails"
        case .videoStoryboard: "Generate timestamped contact sheets & frame grids from videos"
        case .videoCrop: "Reframe videos to 9:16, 1:1, or custom crops with optional watermark"
        case .videoGIF: "Export trimmed video clips to looping GIF or APNG with boomerang & size meter"
        case .videoTrim: "Trim or split videos on a filmstrip timeline with instant lossless passthrough"
        case .colorPalette: "Extract color palettes, audit WCAG contrast & slice app icons"
        case .photoCollage: "Arrange photos into clean grids, bento layouts & polaroid sheets"
        case .watermarkFrame: "Add gallery EXIF camera frames and tiled watermarks across batches"
        }
    }

    public var sidebarPage: ExtraToolPage {
        ExtraToolPage(id: id, title: title, systemImage: systemImage, tint: tint)
    }
}
