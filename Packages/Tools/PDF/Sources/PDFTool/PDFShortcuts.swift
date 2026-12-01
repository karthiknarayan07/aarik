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
