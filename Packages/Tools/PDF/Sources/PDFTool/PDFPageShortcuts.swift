import AppIntents
import Foundation
import UniformTypeIdentifiers

private enum PDFPageIntentSupport {
    static var store: PDFTemporaryStore {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "PDFTool-Shortcuts", directoryHint: .isDirectory)
        return PDFTemporaryStore(root: root)
    }

    static func output(_ url: URL, name: String) -> IntentFile {
        var file = IntentFile(fileURL: url, filename: name, type: .pdf)
        file.removedOnCompletion = true
        return file
    }
}

public struct ExtractPDFPagesIntent: AppIntent {
    public static let title: LocalizedStringResource = "Extract PDF Pages"
    public static let description = IntentDescription(
        "Makes a verified PDF from the selected page numbers. Use Save File to keep the result.", categoryName: "PDF")
    public static let supportedModes: IntentModes = .foreground

    @Parameter(title: "PDF", supportedContentTypes: [.pdf])
    public var file: IntentFile
    @Parameter(title: "Page Numbers", description: "Page numbers start at 1.")
    public var pages: [Int]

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
        let input = try await file.file(contentType: .pdf)
        let output = try await PDFShortcutRunner.extract(
            input: input.fileURL, pages: pages, store: PDFPageIntentSupport.store)
        return .result(value: PDFPageIntentSupport.output(output, name: "Extracted.pdf"))
    }
}

public enum PDFShortcutRotation: String, AppEnum {
    case clockwise, counterclockwise, upsideDown
    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Rotation"
    public static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .clockwise: "90° Clockwise", .counterclockwise: "90° Counterclockwise", .upsideDown: "180°",
    ]
    var degrees: Int {
        switch self {
        case .clockwise: 90
        case .counterclockwise: 270
        case .upsideDown: 180
        }
    }
}

public struct RotatePDFPagesIntent: AppIntent {
    public static let title: LocalizedStringResource = "Rotate PDF Pages"
    public static let description = IntentDescription(
        "Rotates selected pages in a verified PDF copy. Use Save File to keep the result.", categoryName: "PDF")
    public static let supportedModes: IntentModes = .foreground

    @Parameter(title: "PDF", supportedContentTypes: [.pdf])
    public var file: IntentFile
    @Parameter(title: "Page Numbers", description: "Page numbers start at 1.")
    public var pages: [Int]
    @Parameter(title: "Rotation", default: .clockwise)
    public var rotation: PDFShortcutRotation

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
        let input = try await file.file(contentType: .pdf)
        let output = try await PDFShortcutRunner.rotate(
            input: input.fileURL, pages: pages, degrees: rotation.degrees, store: PDFPageIntentSupport.store)
        return .result(value: PDFPageIntentSupport.output(output, name: "Rotated.pdf"))
    }
}
