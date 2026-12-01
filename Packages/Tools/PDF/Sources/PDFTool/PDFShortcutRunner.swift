import AppCore
import Foundation

/// Makes a verified temporary copy for Shortcuts without changing the inputs.
enum PDFShortcutRunner {
    static func merge(inputs: [URL], store: PDFTemporaryStore) async throws -> URL {
        guard inputs.count >= 2 else { throw PDFError.invalidInput }
        let output = try store.makeOutput(named: "Merged.pdf")
        let worker = Task.detached(priority: .userInitiated) {
            let space = DiskSpaceCheck()
            let owner = UUID()
            defer { space.release(owner: owner) }
            let staged = try PDFInputStager.stage(inputs, beside: output, space: space, owner: owner)
            defer { for input in staged { try? FileManager.default.removeItem(at: input) } }
            try PDFProcessor.run(inputs: staged, output: output, operation: .merge)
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
