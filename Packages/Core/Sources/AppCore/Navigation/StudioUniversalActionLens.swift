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
    case colorPalette
    case photoCollage
    case pdfCompress
    case pdfMerge
    case pdfOrganize
    case pdfBatchOCR
    case pdfFillForm
    case stripMetadata
    case specMatrix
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
        case .colorPalette: "Color Palette"
        case .photoCollage: "Photo Collage"
        case .pdfCompress: "Optimize PDF"
        case .pdfMerge: "Merge PDFs"
        case .pdfOrganize: "Organize Pages"
        case .pdfBatchOCR: "Batch Vision OCR"
        case .pdfFillForm: "Fill PDF Form"
        case .stripMetadata: "Strip Metadata"
        case .specMatrix: "Spec Matrix"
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
        case .colorPalette: "Extract color palettes, audit contrast, and slice assets"
        case .photoCollage: "Arrange photos into clean grids and bento layouts"
        case .pdfCompress: "Make a lighter verified copy ready for email or uploads"
        case .pdfMerge: "Combine PDFs into a single ordered document offline"
        case .pdfOrganize: "Reorder, rotate, delete, or extract PDF pages visually"
        case .pdfBatchOCR: "Recognize text and extract entities offline with Vision"
        case .pdfFillForm: "Complete interactive PDF form fields and optionally flatten"
        case .stripMetadata: "Remove GPS, camera serials, and author tags into clean copies"
        case .specMatrix: "Compare codecs, dimensions, and file specs side by side"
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
        case .colorPalette: "paintpalette.fill"
        case .photoCollage: "rectangle.grid.2x2.fill"
        case .pdfCompress: "arrow.down.circle.fill"
        case .pdfMerge: "doc.on.doc.fill"
        case .pdfOrganize: "rectangle.grid.2x2"
        case .pdfBatchOCR: "text.viewfinder"
        case .pdfFillForm: "list.bullet.clipboard.fill"
        case .stripMetadata: "shield.checkered"
        case .specMatrix: "tablecells"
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
        case .colorPalette: .pink
        case .photoCollage: .orange
        case .pdfCompress: .orange
        case .pdfMerge: .orange
        case .pdfOrganize: .red
        case .pdfBatchOCR: .indigo
        case .pdfFillForm: .teal
        case .stripMetadata: .green
        case .specMatrix: .teal
        case .cleanArchive: .indigo
        case .continuityDrop: .teal
        case .dropShelf: .purple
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

    private static let maxSuggestions = 6

    /// Classifies `urls` using `UniversalDropClassifier`, filename extensions, and `UTType` conformance, returning
    /// the top 4–6 contextual actions across all suites.
    public static func plan(for urls: [URL], includeMacShelf: Bool = false) -> StudioLensPlan {
        guard !urls.isEmpty else {
            return StudioLensPlan(fileCount: 0, summary: "No files ready", suggestions: [])
        }

        var videoCount = 0
        var imageCount = 0
        var pdfCount = 0
        var audioCount = 0
        var otherCount = 0

        for url in urls {
            switch classify(url) {
            case .video: videoCount += 1
            case .image: imageCount += 1
            case .pdf: pdfCount += 1
            case .audio: audioCount += 1
            case .unsupported: otherCount += 1
            }
        }

        let total = urls.count
        let summary = makeSummary(
            total: total,
            videoCount: videoCount,
            imageCount: imageCount,
            pdfCount: pdfCount,
            audioCount: audioCount,
            otherCount: otherCount
        )

        var kinds = prioritizedKinds(
            total: total,
            videoCount: videoCount,
            imageCount: imageCount,
            pdfCount: pdfCount,
            audioCount: audioCount,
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

    private static func classify(_ url: URL) -> DropItemCategory {
        guard !url.hasDirectoryPath else { return .unsupported }
        let ext = url.pathExtension.lowercased()

        if !ext.isEmpty {
            if ext == "pdf" { return .pdf }
            if knownVideoExtensions.contains(ext) { return .video }
            if knownImageExtensions.contains(ext) { return .image }
            if knownAudioExtensions.contains(ext) { return .audio }
            if let type = UTType(filenameExtension: ext) {
                let detected = UniversalDropClassifier.category(
                    contentType: type,
                    isDirectory: false,
                    isPackage: false
                )
                if detected != .unsupported {
                    return detected
                }
                if type.conforms(to: .video) {
                    return .video
                }
            }
            return .unsupported
        }

        guard let diskType = UniversalDropClassifier.diskContentType(of: url) else {
            return .unsupported
        }
        let detected = UniversalDropClassifier.category(
            contentType: diskType,
            isDirectory: false,
            isPackage: false
        )
        if detected != .unsupported {
            return detected
        }
        return diskType.conforms(to: .video) ? .video : .unsupported
    }

    private static func makeSummary(
        total: Int,
        videoCount: Int,
        imageCount: Int,
        pdfCount: Int,
        audioCount: Int,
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
        otherCount: Int,
        includeMacShelf: Bool
    ) -> [StudioLensActionKind] {
        if videoCount == total {
            if total == 1 {
                return [.mediaOptimize, .videoCrop, .videoStoryboard, .stripMetadata, .continuityDrop]
            }
            return includeMacShelf
                ? [.mediaOptimize, .specMatrix, .videoCrop, .stripMetadata, .continuityDrop]
                : [.mediaOptimize, .specMatrix, .videoCrop, .videoStoryboard, .stripMetadata, .continuityDrop]
        }

        if imageCount == total {
            if total == 1 {
                return [.imageStudio, .batchResize, .colorPalette, .stripMetadata, .continuityDrop]
            }
            return includeMacShelf
                ? [.photoCollage, .batchResize, .imageStudio, .stripMetadata, .continuityDrop]
                : [.photoCollage, .batchResize, .imageStudio, .colorPalette, .stripMetadata, .continuityDrop]
        }

        if pdfCount == total {
            if total == 1 {
                return includeMacShelf
                    ? [.pdfCompress, .pdfOrganize, .pdfFillForm, .stripMetadata, .continuityDrop]
                    : [.pdfCompress, .pdfOrganize, .pdfFillForm, .pdfBatchOCR, .stripMetadata, .continuityDrop]
            }
            return [.pdfMerge, .pdfBatchOCR, .pdfCompress, .stripMetadata, .continuityDrop]
        }

        if audioCount == total {
            return [.mediaOptimize, .specMatrix, .stripMetadata, .cleanArchive, .continuityDrop]
        }

        if otherCount == total {
            return [.cleanArchive, .stripMetadata, .specMatrix, .continuityDrop]
        }

        // Mixed file selections across multiple media or document types.
        if pdfCount > 0, imageCount > 0, videoCount == 0, audioCount == 0, otherCount == 0 {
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
