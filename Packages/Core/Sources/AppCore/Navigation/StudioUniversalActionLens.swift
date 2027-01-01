import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Contextual cross-suite actions suggested by the Universal Action Lens for any set of dropped or imported files.
public enum StudioLensActionKind: String, CaseIterable, Identifiable, Sendable {
    case mediaOptimize
    case videoCrop
    case videoStoryboard
    case imageStudio
    case batchResize
    case exifFrameWatermark
    case colorPalette
    case photoCollage
    case pdfCompress
    case pdfMerge
    case pdfOrganize
    case pdfBatchOCR
    case pdfFillForm
    case extractPDFTables
    case editPDFOutline
    case stripMetadata
    case specMatrix
    case archivePeek
    case dataTable
    case checksum
    case checksumManifest
    case cleanArchive
    case continuityDrop
    case dropShelf

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mediaOptimize: "Optimize Media"
        case .videoCrop: "Video Crop & Watermark"
        case .videoStoryboard: "Video Storyboard"
        case .imageStudio: "Image Studio"
        case .batchResize: "Batch Resize & Crop"
        case .exifFrameWatermark: "EXIF Frame & Watermark"
        case .colorPalette: "Color Palette"
        case .photoCollage: "Photo Collage"
        case .pdfCompress: "Optimize PDF"
        case .pdfMerge: "Merge PDFs"
        case .pdfOrganize: "Organize Pages"
        case .pdfBatchOCR: "Batch Vision OCR"
        case .pdfFillForm: "Fill PDF Form"
        case .extractPDFTables: "Extract Tables & Invoices"
        case .editPDFOutline: "Edit Outline & Split Chapters"
        case .stripMetadata: "Strip Metadata"
        case .specMatrix: "Spec Matrix"
        case .archivePeek: "Peek & Selective Extract"
        case .dataTable: "Open in Data Table Studio"
        case .checksum: "Checksum & Verify"
        case .checksumManifest: "Folder Checksum Manifest"
        case .cleanArchive: "Clean Archive & Vault"
        case .continuityDrop: "Continuity Drop"
        case .dropShelf: "Add to Drop Shelf"
        }
    }

    public var subtitle: String {
        switch self {
        case .mediaOptimize: "Reduce file size offline while preserving quality and metadata"
        case .videoCrop: "Reframe to 9:16, 1:1, or custom crops with watermark"
        case .videoStoryboard: "Generate timestamped frame grids and contact sheets"
        case .imageStudio: "Remove background, frame screenshots, and blur redactions"
        case .batchResize: "Resize and crop images for web, social, or thumbnails"
        case .exifFrameWatermark: "Add camera EXIF gallery frame or watermark"
        case .colorPalette: "Extract color palettes, audit contrast, and slice assets"
        case .photoCollage: "Arrange photos into clean grids and bento layouts"
        case .pdfCompress: "Make a lighter verified copy ready for email or uploads"
        case .pdfMerge: "Combine PDFs into a single ordered document offline"
        case .pdfOrganize: "Reorder, rotate, delete, or extract PDF pages visually"
        case .pdfBatchOCR: "Recognize text and extract entities offline with Vision"
        case .pdfFillForm: "Complete interactive PDF form fields and optionally flatten"
        case .extractPDFTables: "Export PDF tables to CSV, Excel TSV, or JSON"
        case .editPDFOutline: "Edit bookmarks or split PDF by chapter"
        case .stripMetadata: "Remove GPS, camera serials, and author tags into clean copies"
        case .specMatrix: "Compare codecs, dimensions, and file specs side by side"
        case .archivePeek: "Inspect ZIP contents without unpacking"
        case .dataTable: "Filter, sort, profile columns & convert CSV/TSV/JSON"
        case .checksum: "Compute SHA-256 or SHA-512 checksums and verify integrity offline"
        case .checksumManifest: "Generate or verify SHA-256/512 folder manifests"
        case .cleanArchive: "Bundle clean ZIP archives or encrypted vaults offline"
        case .continuityDrop: "Send directly to a nearby Mac, iPhone, or iPad locally"
        case .dropShelf: "Stage files on the floating Mac shelf for later chaining"
        }
    }

    public var systemImage: String {
        switch self {
        case .mediaOptimize: "film"
        case .videoCrop: "crop"
        case .videoStoryboard: "film.stack"
        case .imageStudio: "wand.and.stars.inverse"
        case .batchResize: "aspectratio"
        case .exifFrameWatermark: "photo.artframe"
        case .colorPalette: "paintpalette.fill"
        case .photoCollage: "rectangle.grid.2x2.fill"
        case .pdfCompress: "arrow.down.circle.fill"
        case .pdfMerge: "doc.on.doc.fill"
        case .pdfOrganize: "rectangle.grid.2x2"
        case .pdfBatchOCR: "text.viewfinder"
        case .pdfFillForm: "list.bullet.clipboard.fill"
        case .extractPDFTables: "tablecells.fill"
        case .editPDFOutline: "list.bullet.indent"
        case .stripMetadata: "shield.checkered"
        case .specMatrix: "tablecells"
        case .archivePeek: "doc.zipper"
        case .dataTable: "tablecells.badge.ellipsis"
        case .checksum: "checkmark.shield.fill"
        case .checksumManifest: "checkmark.seal.fill"
        case .cleanArchive: "archivebox.fill"
        case .continuityDrop: "antenna.radiowaves.left.and.right"
        case .dropShelf: "tray.and.arrow.down"
        }
    }

    public var tint: Color {
        switch self {
        case .mediaOptimize: .blue
        case .videoCrop: .teal
        case .videoStoryboard: .indigo
        case .imageStudio: .purple
        case .batchResize: .cyan
        case .exifFrameWatermark: .orange
        case .colorPalette: .pink
        case .photoCollage: .orange
        case .pdfCompress: .orange
        case .pdfMerge: .orange
        case .pdfOrganize: .red
        case .pdfBatchOCR: .indigo
        case .pdfFillForm: .teal
        case .extractPDFTables: .teal
        case .editPDFOutline: .purple
        case .stripMetadata: .green
        case .specMatrix: .teal
        case .archivePeek: .indigo
        case .dataTable: .teal
        case .checksum: .green
        case .checksumManifest: .green
        case .cleanArchive: .indigo
        case .continuityDrop: .teal
        case .dropShelf: .purple
        }
    }

    public var toolID: String {
        switch self {
        case .mediaOptimize: "downscale-video"
        case .videoCrop, .videoStoryboard, .imageStudio, .batchResize, .exifFrameWatermark,
            .colorPalette, .photoCollage, .archivePeek, .dataTable, .checksum, .checksumManifest, .cleanArchive:
            "filelab"
        case .pdfCompress, .pdfMerge, .pdfOrganize, .pdfBatchOCR, .pdfFillForm,
            .extractPDFTables, .editPDFOutline:
            "pdf"
        case .stripMetadata, .specMatrix:
            "metadata"
        case .continuityDrop:
            "continuity"
        case .dropShelf:
            "shelf"
        }
    }

    public var page: String? {
        switch self {
        case .mediaOptimize, .continuityDrop, .dropShelf: nil
        case .videoCrop: "video-crop"
        case .videoStoryboard: "video-storyboard"
        case .imageStudio: "image-studio"
        case .batchResize: "batch-resize"
        case .exifFrameWatermark: "watermark-frame"
        case .colorPalette: "color-palette"
        case .photoCollage: "photo-collage"
        case .pdfCompress: "compress"
        case .pdfMerge: "merge"
        case .pdfOrganize: "organize"
        case .pdfBatchOCR: "batchOCR"
        case .pdfFillForm: "fillForm"
        case .extractPDFTables: "extractTables"
        case .editPDFOutline: "outlineEditor"
        case .stripMetadata: "scrub"
        case .specMatrix: "specMatrix"
        case .archivePeek: "archive-peek"
        case .dataTable: "data-table"
        case .checksum: "checksum"
        case .checksumManifest: "checksum-manifest"
        case .cleanArchive: "archive"
        }
    }
}

/// One ranked contextual action recommendation displayed by the Universal Action Lens.
public struct StudioLensSuggestion: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: StudioLensActionKind
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let tint: Color

    public init(
        id: String? = nil,
        kind: StudioLensActionKind,
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color
    ) {
        self.id = id ?? kind.rawValue
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
    }
}

/// Ranked recommendation set produced by `StudioUniversalActionLensEngine` for a file selection.
public struct StudioLensPlan: Equatable, Sendable {
    public let fileCount: Int
    public let summary: String
    public let suggestions: [StudioLensSuggestion]

    public init(fileCount: Int, summary: String, suggestions: [StudioLensSuggestion]) {
        self.fileCount = fileCount
        self.summary = summary
        self.suggestions = suggestions
    }
}

/// Input category recognized by `StudioUniversalActionLensEngine`.
public enum StudioLensInputCategory: String, CaseIterable, Equatable, Sendable {
    case video
    case image
    case pdf
    case audio
    case zipArchive
    case tabularData
    case checksumManifest
    case other
}

/// Deterministic offline planner that inspects dropped or selected file URLs and suggests the sharpest cross-suite
/// actions without performing network requests or blocking the main actor.
public enum StudioUniversalActionLensEngine: Sendable {
    private static let knownImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif",
        "gif", "bmp", "avif", "svg", "dng", "cr2", "cr3", "nef", "arw",
    ]

    private static let knownVideoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "mkv", "webm", "avi", "ts", "mts", "m2ts", "3gp",
    ]

    private static let knownAudioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aiff", "aif", "caf", "flac", "aac", "opus", "ogg",
    ]

    private static let knownTabularExtensions: Set<String> = [
        "csv", "tsv", "json",
    ]

    private static let knownManifestExtensions: Set<String> = [
        "sha256", "sha512",
    ]

    private static let maxSuggestions = 8

    /// Classifies `urls` using `UniversalDropClassifier`, filename extensions, and `UTType` conformance, returning
    /// the top 4–8 contextual actions across all suites.
    public static func plan(for urls: [URL], includeMacShelf: Bool = false) -> StudioLensPlan {
        guard !urls.isEmpty else {
            return StudioLensPlan(fileCount: 0, summary: "No files ready", suggestions: [])
        }

        var videoCount = 0
        var imageCount = 0
        var pdfCount = 0
        var audioCount = 0
        var zipCount = 0
        var tabularCount = 0
        var manifestCount = 0
        var folderCount = 0
        var otherCount = 0

        for url in urls {
            if isDirectoryURL(url) {
                folderCount += 1
            }
            switch classify(url) {
            case .video: videoCount += 1
            case .image: imageCount += 1
            case .pdf: pdfCount += 1
            case .audio: audioCount += 1
            case .zipArchive: zipCount += 1
            case .tabularData: tabularCount += 1
            case .checksumManifest: manifestCount += 1
            case .other: otherCount += 1
            }
        }

        let total = urls.count
        let summary = makeSummary(
            total: total,
            videoCount: videoCount,
            imageCount: imageCount,
            pdfCount: pdfCount,
            audioCount: audioCount,
            zipCount: zipCount,
            tabularCount: tabularCount,
            manifestCount: manifestCount,
            folderCount: folderCount,
            otherCount: otherCount
        )

        var kinds = prioritizedKinds(
            total: total,
            videoCount: videoCount,
            imageCount: imageCount,
            pdfCount: pdfCount,
            audioCount: audioCount,
            zipCount: zipCount,
            tabularCount: tabularCount,
            manifestCount: manifestCount,
            folderCount: folderCount,
            otherCount: otherCount,
            includeMacShelf: includeMacShelf
        )

        if includeMacShelf {
            kinds = attachDropShelf(to: kinds)
        }

        let suggestions = deduplicated(kinds)
            .prefix(maxSuggestions)
            .map { makeSuggestion(for: $0, fileCount: total) }

        return StudioLensPlan(fileCount: total, summary: summary, suggestions: Array(suggestions))
    }

    /// Classifies a single file URL into a lens input category, distinguishing `.zip` archives, tabular datasets,
    /// checksum manifests, `.aar` vaults, and generic files.
    public static func classify(_ url: URL) -> StudioLensInputCategory {
        guard !isDirectoryURL(url) else { return .other }
        let ext = url.pathExtension.lowercased()

        if !ext.isEmpty {
            if ext == "zip" { return .zipArchive }
            if ext == "aar" { return .other }
            if ext == "pdf" { return .pdf }
            if knownTabularExtensions.contains(ext) { return .tabularData }
            if knownManifestExtensions.contains(ext) { return .checksumManifest }
            if knownVideoExtensions.contains(ext) { return .video }
            if knownImageExtensions.contains(ext) { return .image }
            if knownAudioExtensions.contains(ext) { return .audio }
            if let type = UTType(filenameExtension: ext) {
                let detected = UniversalDropClassifier.category(
                    contentType: type,
                    isDirectory: false,
                    isPackage: false
                )
                if let mapped = mapDropCategory(detected) {
                    return mapped
                }
                if type.conforms(to: .video) {
                    return .video
                }
            }
            return .other
        }

        guard let diskType = UniversalDropClassifier.diskContentType(of: url) else {
            return .other
        }
        if diskType == .zip {
            return .zipArchive
        }
        if diskType == .commaSeparatedText || diskType == .tabSeparatedText || diskType == .json {
            return .tabularData
        }
        let detected = UniversalDropClassifier.category(
            contentType: diskType,
            isDirectory: false,
            isPackage: false
        )
        if let mapped = mapDropCategory(detected) {
            return mapped
        }
        return diskType.conforms(to: .video) ? .video : .other
    }

    private static func isDirectoryURL(_ url: URL) -> Bool {
        if url.hasDirectoryPath { return true }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func mapDropCategory(_ category: DropItemCategory) -> StudioLensInputCategory? {
        switch category {
        case .video: .video
        case .image: .image
        case .pdf: .pdf
        case .audio: .audio
        case .unsupported: nil
        }
    }

    private static func makeSummary(
        total: Int,
        videoCount: Int,
        imageCount: Int,
        pdfCount: Int,
        audioCount: Int,
        zipCount: Int,
        tabularCount: Int,
        manifestCount: Int,
        folderCount: Int,
        otherCount: Int
    ) -> String {
        if videoCount == total {
            return total == 1 ? "1 Video ready" : "\(total) Videos ready"
        }
        if imageCount == total {
            return total == 1 ? "1 Photo ready" : "\(total) Photos ready"
        }
        if pdfCount == total {
            return total == 1 ? "1 PDF ready" : "\(total) PDFs ready"
        }
        if audioCount == total {
            return total == 1 ? "1 Audio File ready" : "\(total) Audio Files ready"
        }
        if zipCount == total {
            return total == 1 ? "1 ZIP Archive ready" : "\(total) ZIP Archives ready"
        }
        if tabularCount == total {
            return total == 1 ? "1 Data Table ready" : "\(total) Data Tables ready"
        }
        if manifestCount == total {
            return total == 1 ? "1 Checksum Manifest ready" : "\(total) Checksum Manifests ready"
        }
        if folderCount == total {
            return total == 1 ? "1 Folder ready" : "\(total) Folders ready"
        }
        if otherCount == total {
            return total == 1 ? "1 File ready" : "\(total) Files ready"
        }
        return "\(total) Mixed Files"
    }

    private static func prioritizedKinds(
        total: Int,
        videoCount: Int,
        imageCount: Int,
        pdfCount: Int,
        audioCount: Int,
        zipCount: Int,
        tabularCount: Int,
        manifestCount: Int,
        folderCount: Int,
        otherCount: Int,
        includeMacShelf: Bool
    ) -> [StudioLensActionKind] {
        if videoCount == total {
            if total == 1 {
                return [.mediaOptimize, .videoCrop, .videoStoryboard, .stripMetadata, .continuityDrop]
            }
            return [.mediaOptimize, .specMatrix, .videoCrop, .videoStoryboard, .stripMetadata, .continuityDrop]
        }

        if imageCount == total {
            if total == 1 {
                return [
                    .imageStudio, .batchResize, .exifFrameWatermark,
                    .colorPalette, .stripMetadata, .continuityDrop,
                ]
            }
            return [
                .photoCollage, .batchResize, .exifFrameWatermark,
                .imageStudio, .colorPalette, .stripMetadata, .continuityDrop,
            ]
        }

        if pdfCount == total {
            if total == 1 {
                return includeMacShelf
                    ? [
                        .pdfCompress, .pdfOrganize, .extractPDFTables, .editPDFOutline,
                        .pdfBatchOCR, .pdfFillForm, .stripMetadata,
                    ]
                    : [
                        .pdfCompress, .pdfOrganize, .extractPDFTables, .editPDFOutline,
                        .pdfBatchOCR, .pdfFillForm, .stripMetadata, .continuityDrop,
                    ]
            }
            return [.pdfMerge, .pdfBatchOCR, .pdfCompress, .extractPDFTables, .stripMetadata, .continuityDrop]
        }

        if zipCount == total {
            if total == 1 {
                return [.archivePeek, .checksum, .continuityDrop, .cleanArchive]
            }
            return [.archivePeek, .checksum, .cleanArchive, .continuityDrop]
        }

        if tabularCount == total {
            return [.dataTable, .checksum, .cleanArchive, .continuityDrop]
        }

        if manifestCount == total {
            return [.checksumManifest, .checksum, .cleanArchive, .continuityDrop]
        }

        if audioCount == total {
            return [.mediaOptimize, .specMatrix, .stripMetadata, .cleanArchive, .continuityDrop]
        }

        if otherCount == total {
            if folderCount == total {
                return [.cleanArchive, .checksumManifest, .stripMetadata, .specMatrix, .continuityDrop]
            }
            return [.cleanArchive, .stripMetadata, .specMatrix, .continuityDrop]
        }

        // Mixed file selections across multiple media or document types.
        if pdfCount > 0, imageCount > 0, videoCount == 0, audioCount == 0, zipCount == 0,
            tabularCount == 0, manifestCount == 0, otherCount == 0
        {
            return [.pdfBatchOCR, .cleanArchive, .stripMetadata, .specMatrix, .continuityDrop]
        }

        if videoCount > 0 || imageCount > 0 {
            return [.mediaOptimize, .cleanArchive, .stripMetadata, .specMatrix, .continuityDrop]
        }

        return [.cleanArchive, .stripMetadata, .specMatrix, .continuityDrop]
    }

    private static func attachDropShelf(to kinds: [StudioLensActionKind]) -> [StudioLensActionKind] {
        var updated = deduplicated(kinds)
        guard !updated.contains(.dropShelf) else { return updated }
        if updated.count >= maxSuggestions {
            updated.removeLast()
        }
        updated.append(.dropShelf)
        return updated
    }

    private static func deduplicated(_ kinds: [StudioLensActionKind]) -> [StudioLensActionKind] {
        var seen: Set<StudioLensActionKind> = []
        var result: [StudioLensActionKind] = []
        for kind in kinds where seen.insert(kind).inserted {
            result.append(kind)
        }
        return result
    }

    private static func makeSuggestion(for kind: StudioLensActionKind, fileCount: Int) -> StudioLensSuggestion {
        let subtitle: String
        switch kind {
        case .pdfMerge where fileCount > 1:
            subtitle = "Combine \(fileCount) PDFs into one ordered document offline"
        case .photoCollage where fileCount > 1:
            subtitle = "Arrange \(fileCount) photos into a clean grid or bento collage"
        case .batchResize where fileCount > 1:
            subtitle = "Resize and crop all \(fileCount) photos in one offline pass"
        case .exifFrameWatermark where fileCount > 1:
            subtitle = "Add EXIF gallery frames or watermarks across \(fileCount) photos offline"
        case .checksum where fileCount > 1:
            subtitle = "Compute and verify SHA-256 or SHA-512 digests across \(fileCount) files"
        case .specMatrix where fileCount > 1:
            subtitle = "Compare specs across \(min(fileCount, 10)) files side by side"
        default:
            subtitle = kind.subtitle
        }

        return StudioLensSuggestion(
            kind: kind,
            title: kind.title,
            subtitle: subtitle,
            systemImage: kind.systemImage,
            tint: kind.tint
        )
    }
}
