import AppCore
import Foundation

/// Files providers may move or download an item during a coordinated read. Stage each input while access is held.
enum PDFInputStager {
    static func stage(
        _ inputs: [URL], beside output: URL, space: DiskSpaceCheck = DiskSpaceCheck(), owner: UUID? = nil,
        recordIdentity: ((Int, PDFSourceIdentity?) -> Void)? = nil
    ) throws -> [URL] {
        var staged: [URL] = []
        var expectedOutputBytes: Int64 = 0
        for (index, input) in inputs.enumerated() {
            try Task.checkCancellation()
            let access = input.startAccessingSecurityScopedResource()
            defer { if access { input.stopAccessingSecurityScopedResource() } }
            let destination = output.deletingLastPathComponent().appending(path: ".input-\(UUID().uuidString).pdf")
            var coordinationError: NSError?
            var copyResult: Result<Void, any Error>?
            NSFileCoordinator().coordinate(readingItemAt: input, options: [], error: &coordinationError) { url in
                copyResult = Result {
                    let identity = recordIdentity == nil ? nil : PDFSourceIdentity(url: url)
                    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                    let bytes = max((attributes[.size] as? NSNumber)?.int64Value ?? 0, 0)
                    let (sum, overflow) = expectedOutputBytes.addingReportingOverflow(bytes)
                    let expected = overflow ? Int64.max : sum
                    let (need, needOverflow) = expected.addingReportingOverflow(bytes)
                    try space.verify(
                        [SpaceNeed(url: output, bytes: needOverflow ? Int64.max : need)], reservingFor: owner)
                    try FileManager.default.copyItem(at: url, to: destination)
                    try Task.checkCancellation()
                    let after = recordIdentity == nil ? nil : PDFSourceIdentity(url: url)
                    recordIdentity?(index, identity == after ? identity : nil)
                    expectedOutputBytes = expected
                }
            }
            if let coordinationError { throw coordinationError }
            guard let copyResult else { throw PDFError.invalidInput }
            try copyResult.get()
            staged.append(destination)
        }
        return staged
    }
}
