import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Destinations that can receive exported studio output URLs in a chained workflow.
public enum StudioOutputChainTarget: String, CaseIterable, Identifiable, Sendable {
    case stripMetadata
    case mediaStudio
    case watermarkFrame
    case extractTables
    case outlineEditor
    case archivePeek
    case dataTable
    case checksumManifest
    case cleanArchive
    case continuityDrop
    case dropShelf

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stripMetadata: "Strip Metadata"
        case .mediaStudio: "Media Studio"
        case .watermarkFrame: "EXIF Frame & Watermark"
        case .extractTables: "Extract PDF Tables"
        case .outlineEditor: "Edit PDF Outline"
        case .archivePeek: "Archive Peek & Extract"
        case .dataTable: "Data Table Studio"
        case .checksumManifest: "Folder Checksum Manifest"
        case .cleanArchive: "Clean ZIP / Vault"
        case .continuityDrop: "Continuity Drop"
        case .dropShelf: "Add to Drop Shelf"
        }
    }

    public var systemImage: String {
        switch self {
        case .stripMetadata: "shield.checkered"
        case .mediaStudio: "film"
        case .watermarkFrame: "photo.artframe"
        case .extractTables: "tablecells.fill"
        case .outlineEditor: "list.bullet.indent"
        case .archivePeek: "doc.zipper"
        case .dataTable: "tablecells.badge.ellipsis"
        case .checksumManifest: "checkmark.seal.fill"
        case .cleanArchive: "archivebox"
        case .continuityDrop: "antenna.radiowaves.left.and.right"
        case .dropShelf: "tray.and.arrow.down"
        }
    }

    public var tint: Color {
        switch self {
        case .stripMetadata: .green
        case .mediaStudio: .blue
        case .watermarkFrame: .orange
        case .extractTables: .teal
        case .outlineEditor: .purple
        case .archivePeek: .indigo
        case .dataTable: .teal
        case .checksumManifest: .green
        case .cleanArchive: .indigo
        case .continuityDrop: .teal
        case .dropShelf: .purple
        }
    }

    /// Returns `true` for destinations that only exist on macOS.
    public var isMacOnly: Bool {
        self == .dropShelf
    }

    /// Returns all chain targets supported on the current platform.
    public static var availableTargets: [StudioOutputChainTarget] {
        #if os(macOS)
            allCases
        #else
            allCases.filter { !$0.isMacOnly }
        #endif
    }

    /// Returns platform-supported chain targets tailored to the file types present in `urls`.
    /// `.zip` outputs include `.archivePeek`, `.pdf` outputs include `.extractTables` and `.outlineEditor`,
    /// image outputs include `.watermarkFrame`, tabular `.csv`/`.tsv`/`.json` outputs include `.dataTable`,
    /// and folder or `.sha256`/`.sha512` manifest outputs include `.checksumManifest`.
    public static func targets(for urls: [URL]) -> [StudioOutputChainTarget] {
        let hasZIP = urls.contains(where: SmartPasteClassifier.isZIPArchive)
        let hasPDF = urls.contains(where: SmartPasteClassifier.isPDF)
        let hasImage = urls.contains(where: SmartPasteClassifier.isImage)
        let hasTabularData = urls.contains(where: SmartPasteClassifier.isTabularData)
        let hasManifestOrFolder = urls.contains(where: SmartPasteClassifier.isChecksumManifestOrFolder)

        return availableTargets.filter { target in
            switch target {
            case .archivePeek:
                return hasZIP
            case .extractTables, .outlineEditor:
                return hasPDF
            case .watermarkFrame:
                return hasImage
            case .dataTable:
                return hasTabularData
            case .checksumManifest:
                return hasManifestOrFolder
            case .stripMetadata, .mediaStudio, .cleanArchive, .continuityDrop, .dropShelf:
                return true
            }
        }
    }
}

/// Environment-injectable action for forwarding finished output files to another studio target.
public struct StudioOutputChainAction: Sendable {
    public let handler: @MainActor ([URL], StudioOutputChainTarget) -> Void

    public init(_ handler: @escaping @MainActor ([URL], StudioOutputChainTarget) -> Void) {
        self.handler = handler
    }

    @MainActor
    public func callAsFunction(_ urls: [URL], target: StudioOutputChainTarget) {
        handler(urls, target)
    }
}

extension EnvironmentValues {
    @Entry public var studioChainOutput: StudioOutputChainAction? = nil
}

/// Unambiguous destination chosen immediately for single-intent clipboard content.
public enum SmartPasteDirectDestination: Equatable, Sendable {
    case devUtils(text: String)
    case qrStudio(text: String)
    case fileLabVault(url: URL)
    case archivePeek(url: URL)
    case dataTable(url: URL)
    case checksumManifest(url: URL)
}

/// Quick-pick action chip offered when pasted content fits multiple studio tools.
public enum SmartPasteChoiceAction: String, CaseIterable, Identifiable, Sendable {
    case imageStudio
    case batchResize
    case watermarkFrame
    case colorPalette
    case videoCrop
    case videoStoryboard
    case mediaStudio
    case pdfCompress
    case pdfMerge
    case pdfOrganize
    case pdfBatchOCR
    case extractTables
    case outlineEditor
    case stripMetadata
    case archivePeek
    case cleanArchive
    case continuityDrop
    case devUtils
    case qrStudio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .imageStudio: "Image Studio"
        case .batchResize: "Batch Resize"
        case .watermarkFrame: "EXIF Frame & Watermark"
        case .colorPalette: "Color Palette"
        case .videoCrop: "Video Crop"
        case .videoStoryboard: "Storyboard"
        case .mediaStudio: "Media Studio"
        case .pdfCompress: "Optimize PDF"
        case .pdfMerge: "Merge PDFs"
        case .pdfOrganize: "Organize Pages"
        case .pdfBatchOCR: "OCR PDF"
        case .extractTables: "Extract Tables"
        case .outlineEditor: "Outline & Chapters"
        case .stripMetadata: "Strip Metadata"
        case .archivePeek: "Archive Peek"
        case .cleanArchive: "Clean Archive"
        case .continuityDrop: "Continuity Drop"
        case .devUtils: "Dev Utils"
        case .qrStudio: "Generate QR"
        }
    }

    public var systemImage: String {
        switch self {
        case .imageStudio: "wand.and.stars.inverse"
        case .batchResize: "arrow.up.left.and.arrow.down.right"
        case .watermarkFrame: "photo.artframe"
        case .colorPalette: "paintpalette"
        case .videoCrop: "crop"
        case .videoStoryboard: "rectangle.split.3x3"
        case .mediaStudio: "film"
        case .pdfCompress: "arrow.down.circle"
        case .pdfMerge: "doc.on.doc"
        case .pdfOrganize: "rectangle.grid.2x2"
        case .pdfBatchOCR: "doc.text.viewfinder"
        case .extractTables: "tablecells.fill"
        case .outlineEditor: "list.bullet.indent"
        case .stripMetadata: "shield.checkered"
        case .archivePeek: "doc.zipper"
        case .cleanArchive: "archivebox"
        case .continuityDrop: "antenna.radiowaves.left.and.right"
        case .devUtils: "chevron.left.forwardslash.chevron.right"
        case .qrStudio: "qrcode"
        }
    }

    public var tint: Color {
        switch self {
        case .imageStudio: .purple
        case .batchResize: .purple
        case .watermarkFrame: .orange
        case .colorPalette: .pink
        case .videoCrop: .blue
        case .videoStoryboard: .blue
        case .mediaStudio: .blue
        case .pdfCompress: .orange
        case .pdfMerge: .orange
        case .pdfOrganize: .orange
        case .pdfBatchOCR: .orange
        case .extractTables: .teal
        case .outlineEditor: .purple
        case .stripMetadata: .green
        case .archivePeek: .indigo
        case .cleanArchive: .indigo
        case .continuityDrop: .teal
        case .devUtils: .mint
        case .qrStudio: .cyan
        }
    }
}

/// Normalized payload attached to a multi-option smart paste decision.
public enum SmartPastePayload: Equatable, Sendable {
    case files([URL])
    case text(String)
}

/// Routing decision produced by `SmartPasteClassifier`.
public enum SmartPasteDecision: Equatable, Sendable {
    case empty
    case direct(SmartPasteDirectDestination)
    case choose(summary: String, options: [SmartPasteChoiceAction], payload: SmartPastePayload)
}

/// Deterministic classifier that routes clipboard files, images, and text to direct tools or picker chips.
public enum SmartPasteClassifier: Sendable {
    private static let knownImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif",
        "gif", "bmp", "avif", "svg", "dng", "cr2", "cr3", "nef", "arw",
    ]

    private static let knownVideoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "mkv", "webm", "avi", "ts", "mts", "m2ts", "3gp",
    ]

    private static let base64URLCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_="
    )

    /// Classifies pasted file URLs, image data presence, or text into a direct route or choice prompt.
    public static func classify(
        urls: [URL],
        text: String? = nil,
        hasImage: Bool = false
    ) -> SmartPasteDecision {
        if !urls.isEmpty {
            return classifyURLs(urls)
        }

        if hasImage {
            return .choose(
                summary: "Clipboard image ready",
                options: [
                    .imageStudio, .batchResize, .watermarkFrame,
                    .colorPalette, .stripMetadata, .continuityDrop,
                ],
                payload: .files([])
            )
        }

        if let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return classifyText(trimmed)
        }

        return .empty
    }

    private static func classifyURLs(_ urls: [URL]) -> SmartPasteDecision {
        if urls.count == 1, isVaultArchive(urls[0]) {
            return .direct(.fileLabVault(url: urls[0]))
        }

        if urls.count == 1, isCSVOrTSV(urls[0]) {
            return .direct(.dataTable(url: urls[0]))
        }

        if urls.count == 1, isChecksumManifest(urls[0]) {
            return .direct(.checksumManifest(url: urls[0]))
        }

        if urls.allSatisfy(isZIPArchive) {
            if urls.count == 1 {
                return .direct(.archivePeek(url: urls[0]))
            }
            return .choose(
                summary: "\(urls.count) ZIP archives pasted",
                options: [.archivePeek, .cleanArchive, .continuityDrop],
                payload: .files(urls)
            )
        }

        if urls.allSatisfy(isPDF) {
            if urls.count == 1 {
                return .choose(
                    summary: "1 PDF pasted",
                    options: [
                        .pdfCompress, .pdfOrganize, .extractTables, .outlineEditor,
                        .pdfBatchOCR, .stripMetadata, .continuityDrop,
                    ],
                    payload: .files(urls)
                )
            }
            return .choose(
                summary: "\(urls.count) PDFs pasted",
                options: [.pdfMerge, .pdfBatchOCR, .stripMetadata, .cleanArchive, .continuityDrop],
                payload: .files(urls)
            )
        }

        if urls.allSatisfy(isImage) {
            let summary = urls.count == 1 ? "1 image pasted" : "\(urls.count) images pasted"
            return .choose(
                summary: summary,
                options: [
                    .imageStudio, .batchResize, .watermarkFrame,
                    .colorPalette, .stripMetadata, .mediaStudio, .continuityDrop,
                ],
                payload: .files(urls)
            )
        }

        if urls.allSatisfy(isVideo) {
            let summary = urls.count == 1 ? "1 video pasted" : "\(urls.count) videos pasted"
            return .choose(
                summary: summary,
                options: [.mediaStudio, .videoCrop, .videoStoryboard, .stripMetadata, .continuityDrop],
                payload: .files(urls)
            )
        }

        let summary = urls.count == 1 ? "1 file pasted" : "\(urls.count) files pasted"
        return .choose(
            summary: summary,
            options: [.stripMetadata, .cleanArchive, .continuityDrop],
            payload: .files(urls)
        )
    }

    private static func classifyText(_ trimmed: String) -> SmartPasteDecision {
        if isJSONObjectOrArray(trimmed) {
            return .direct(.devUtils(text: trimmed))
        }
        if isJWT(trimmed) {
            return .direct(.devUtils(text: trimmed))
        }
        if isHTTPURL(trimmed) {
            return .direct(.qrStudio(text: trimmed))
        }
        return .choose(
            summary: "Text pasted",
            options: [.devUtils, .qrStudio],
            payload: .text(trimmed)
        )
    }

    private static func isVaultArchive(_ url: URL) -> Bool {
        !isDirectory(url) && url.pathExtension.lowercased() == "aar"
    }

    static func isDirectory(_ url: URL) -> Bool {
        if url.hasDirectoryPath { return true }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    static func isCSVOrTSV(_ url: URL) -> Bool {
        guard !isDirectory(url) else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "csv" || ext == "tsv"
    }

    static func isTabularData(_ url: URL) -> Bool {
        guard !isDirectory(url) else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "csv" || ext == "tsv" || ext == "json"
    }

    static func isChecksumManifest(_ url: URL) -> Bool {
        guard !isDirectory(url) else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "sha256" || ext == "sha512"
    }

    static func isChecksumManifestOrFolder(_ url: URL) -> Bool {
        isDirectory(url) || isChecksumManifest(url)
    }

    static func isZIPArchive(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "zip" { return true }
        if !ext.isEmpty { return false }
        return UniversalDropClassifier.diskContentType(of: url) == .zip
    }

    static func isPDF(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return true }
        if !ext.isEmpty {
            return UTType(filenameExtension: ext)?.conforms(to: .pdf) == true
        }
        return UniversalDropClassifier.diskContentType(of: url)?.conforms(to: .pdf) == true
    }

    static func isImage(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        if knownImageExtensions.contains(ext) { return true }
        if !ext.isEmpty {
            return UTType(filenameExtension: ext)?.conforms(to: .image) == true
        }
        return UniversalDropClassifier.diskContentType(of: url)?.conforms(to: .image) == true
    }

    private static func isVideo(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        if knownVideoExtensions.contains(ext) { return true }
        if !ext.isEmpty {
            guard let type = UTType(filenameExtension: ext) else { return false }
            return type.conforms(to: .movie) || type.conforms(to: .video)
        }
        guard let type = UniversalDropClassifier.diskContentType(of: url) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video)
    }

    private static func isJSONObjectOrArray(_ trimmed: String) -> Bool {
        let isObject = trimmed.hasPrefix("{") && trimmed.hasSuffix("}")
        let isArray = trimmed.hasPrefix("[") && trimmed.hasSuffix("]")
        guard isObject || isArray else { return false }
        let data = Data(trimmed.utf8)
        return (try? JSONSerialization.jsonObject(with: data, options: [])) != nil
    }

    private static func isJWT(_ trimmed: String) -> Bool {
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return false
        }
        let segments = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else { return false }
        guard segments[0].count >= 4, segments[1].count >= 4, !segments[2].isEmpty else {
            return false
        }
        guard segments.allSatisfy(isBase64URLSegment) else {
            return false
        }
        if segments[0].hasPrefix("eyJ") {
            return true
        }
        return decodesToJSONObject(segments[0]) && decodesToJSONObject(segments[1])
    }

    private static func isBase64URLSegment(_ segment: Substring) -> Bool {
        guard !segment.isEmpty else { return false }
        return segment.unicodeScalars.allSatisfy { base64URLCharacters.contains($0) }
    }

    private static func decodesToJSONObject(_ segment: Substring) -> Bool {
        var base64 = segment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: base64),
            let object = try? JSONSerialization.jsonObject(with: data, options: [])
        else {
            return false
        }
        return object is [String: Any]
    }

    private static func isHTTPURL(_ trimmed: String) -> Bool {
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return false
        }
        guard let components = URLComponents(string: trimmed),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host,
            !host.isEmpty,
            URL(string: trimmed) != nil
        else {
            return false
        }
        return true
    }
}
