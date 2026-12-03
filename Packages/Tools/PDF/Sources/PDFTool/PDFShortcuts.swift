import AppIntents
import Foundation
import UniformTypeIdentifiers

/// Lets both app targets include the PDF actions in their App Intents metadata.
public struct PDFIntentsPackage: AppIntentsPackage {}

public struct MergePDFsIntent: AppIntent {
    public static let title: LocalizedStringResource = "Merge PDFs"
    public static let description = IntentDescription(
        "Combines PDF files in the supplied order and returns a verified copy. Use Save File to keep the result.",
        categoryName: "PDF")
    public static let supportedModes: IntentModes = .foreground

    @Parameter(title: "PDFs", supportedContentTypes: [.pdf])
    public var files: [IntentFile]

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard files.count >= 2 else { throw $files.needsValueError("Choose at least two PDFs to merge.") }
        let consent = PDFConsent()
        if !consent.isAcknowledged {
            try await requestConfirmation(
                dialog:
                    "PDF copies may have a new creation date. PDFs with forms, signatures, comments, links, bookmarks, attachments or scripts are refused."
            )
            consent.acknowledge()
        }
        var inputs: [URL] = []
        for file in files {
            let representation = try await file.file(contentType: .pdf)
            inputs.append(representation.fileURL)
        }
        let root = FileManager.default.temporaryDirectory.appending(
            path: "PDFTool-Shortcuts", directoryHint: .isDirectory)
        let output = try await PDFShortcutRunner.merge(inputs: inputs, store: PDFTemporaryStore(root: root))
        var result = IntentFile(fileURL: output, filename: "Merged.pdf", type: .pdf)
        result.removedOnCompletion = true
        return .result(value: result)
    }
}

public enum PDFCompressionQualityParameter: String, AppEnum {
    case smaller
    case balanced
    case high

    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "PDF Compression Quality")
    public static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .smaller: "Smaller",
        .balanced: "Balanced",
        .high: "High",
    ]

    var preset: PDFCompressionPreset {
        switch self {
        case .smaller: .smaller
        case .balanced: .balanced
        case .high: .high
        }
    }
}

public struct CompressPDFIntent: AppIntent {
    public static let title: LocalizedStringResource = "Compress PDF"
    public static let description = IntentDescription(
        "Shrinks a large or scanned PDF offline and returns a verified copy. Use Save File to keep the result.",
        categoryName: "PDF")
    public static let supportedModes: IntentModes = .foreground

    @Parameter(title: "PDF", supportedContentTypes: [.pdf])
    public var file: IntentFile

    @Parameter(title: "Quality", default: .balanced)
    public var quality: PDFCompressionQualityParameter

    @Parameter(title: "Keep Searchable Text", default: true)
    public var keepSearchableText: Bool

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let consent = PDFConsent()
        if !consent.isAcknowledged {
            try await requestConfirmation(
                dialog:
                    "PDF copies may have a new creation date. PDFs with forms, signatures, comments, links, bookmarks, attachments or scripts are refused."
            )
            consent.acknowledge()
        }
        let representation = try await file.file(contentType: .pdf)
        let root = FileManager.default.temporaryDirectory.appending(
            path: "PDFTool-Shortcuts", directoryHint: .isDirectory)
        let output = try await PDFShortcutRunner.compress(
            input: representation.fileURL, preset: quality.preset, keepSearchableText: keepSearchableText,
            store: PDFTemporaryStore(root: root))
        var result = IntentFile(fileURL: output, filename: "Compressed.pdf", type: .pdf)
        result.removedOnCompletion = true
        return .result(value: result)
    }
}

public struct OCRPDFIntent: AppIntent {
    public static let title: LocalizedStringResource = "OCR PDF"
    public static let description = IntentDescription(
        "Makes a scanned PDF searchable offline with Apple Vision and returns a verified copy. Use Save File to keep the result.",
        categoryName: "PDF")
    public static let supportedModes: IntentModes = .foreground

    @Parameter(title: "PDF", supportedContentTypes: [.pdf])
    public var file: IntentFile

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let consent = PDFConsent()
        if !consent.isAcknowledged {
            try await requestConfirmation(
                dialog:
                    "PDF copies may have a new creation date. PDFs with forms, signatures, comments, links, bookmarks, attachments or scripts are refused."
            )
            consent.acknowledge()
        }
        let representation = try await file.file(contentType: .pdf)
        let root = FileManager.default.temporaryDirectory.appending(
            path: "PDFTool-Shortcuts", directoryHint: .isDirectory)
        let output = try await PDFShortcutRunner.ocr(
            input: representation.fileURL, store: PDFTemporaryStore(root: root))
        var result = IntentFile(fileURL: output, filename: "Searchable.pdf", type: .pdf)
        result.removedOnCompletion = true
        return .result(value: result)
    }
}
