import AppCore
import SwiftUI
import UniformTypeIdentifiers

public struct DocumentTool: Tool {
    public init() {}
    public let id = "pdf"
    public let title = "PDF"
    public let systemImage = "doc.richtext"
    public func accepts(_ input: MediaInput) -> Bool {
        if case .file(let url) = input { return url.pathExtension.lowercased() == "pdf" }
        return false
    }
}

enum PDFCopyPolicy {
    static func canStart(inputCount: Int, isMerge: Bool, isWorking: Bool, hasResult: Bool, inputsReady: Bool) -> Bool {
        inputCount >= (isMerge ? 2 : 1) && !isWorking && !hasResult && inputsReady
    }
}

/// A verified copy handed to the system's save panel or Files picker. The copy is read lazily from disk.
struct PDFCopyDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf]
    let url: URL?

    init(url: URL?) { self.url = url }
    init(configuration: ReadConfiguration) throws { url = nil }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        return try FileWrapper(url: url, options: [])
    }
}
