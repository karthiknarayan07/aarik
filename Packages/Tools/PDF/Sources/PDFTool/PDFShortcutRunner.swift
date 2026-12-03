import AppCore
import Foundation

/// Makes a verified temporary copy for Shortcuts without changing the inputs.
enum PDFShortcutRunner {
    static func merge(inputs: [URL], store: PDFTemporaryStore) async throws -> URL {
        guard inputs.count >= 2 else { throw PDFError.invalidInput }
        return try await run(inputs: inputs, operation: .merge, name: "Merged.pdf", store: store)
    }

    static func extract(input: URL, pages: [Int], store: PDFTemporaryStore) async throws -> URL {
        let indexes = try indexes(for: pages)
        return try await run(inputs: [input], operation: .extract(pages: indexes), name: "Extracted.pdf", store: store)
    }

    static func rotate(input: URL, pages: [Int], degrees: Int, store: PDFTemporaryStore) async throws -> URL {
        let indexes = try indexes(for: pages)
        guard degrees != 0, degrees % 90 == 0 else { throw PDFError.pages }
        let turns = Dictionary(indexes.map { ($0, degrees) }, uniquingKeysWith: { first, _ in first })
        return try await run(inputs: [input], operation: .rotate(turns), name: "Rotated.pdf", store: store)
    }

    static func compress(
        input: URL, preset: PDFCompressionPreset, keepSearchableText: Bool = true, store: PDFTemporaryStore
    ) async throws -> URL {
        try await run(
            inputs: [input],
            operation: .compress(PDFCompressOptions(preset: preset, keepSearchableText: keepSearchableText)),
            name: "Compressed.pdf",
            store: store
        )
    }

    static func ocr(input: URL, accuracy: PDFOCRAccuracy = .accurate, store: PDFTemporaryStore) async throws -> URL {
        try await run(inputs: [input], operation: .ocr(accuracy), name: "Searchable.pdf", store: store)
    }

    private static func indexes(for pages: [Int]) throws -> [Int] {
        guard !pages.isEmpty, pages.allSatisfy({ $0 > 0 }) else { throw PDFError.pages }
        return pages.map { $0 - 1 }
    }

    private static func run(
        inputs: [URL], operation: PDFOperation, name: String, store: PDFTemporaryStore
    ) async throws -> URL {
        let output = try store.makeOutput(named: name)
        let worker = Task.detached(priority: .userInitiated) {
            let space = DiskSpaceCheck()
            let owner = UUID()
            defer { space.release(owner: owner) }
            let staged = try PDFInputStager.stage(inputs, beside: output, space: space, owner: owner)
            defer { for input in staged { try? FileManager.default.removeItem(at: input) } }
            try PDFProcessor.run(inputs: staged, output: output, operation: operation)
        }
        do {
            try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            return output
        } catch {
            store.discard(output)
            throw error
        }
    }
}
