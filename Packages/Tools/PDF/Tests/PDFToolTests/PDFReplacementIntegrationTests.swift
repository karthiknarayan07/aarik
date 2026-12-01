import CoreGraphics
import Foundation
import Testing

@testable import PDFTool

@MainActor
struct PDFReplacementIntegrationTests {
    @Test func mergedCopyKeepsEvidenceForEachOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let inputs = [root.appending(path: "one.pdf"), root.appending(path: "two.pdf")]
        for url in inputs {
            var bounds = CGRect(x: 0, y: 0, width: 100, height: 120)
            let context = try #require(CGContext(url as CFURL, mediaBox: &bounds, nil))
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 10, y: 10, width: 10, height: 10))
            context.endPDFPage()
            context.closePDF()
        }
        let defaults = try #require(UserDefaults(suiteName: "PDFReplacement-\(UUID().uuidString)"))
        let consent = PDFConsent(defaults: defaults)
        consent.acknowledge()
        let workspace = PDFWorkspace(
            coordinator: PDFWorkCoordinator(),
            session: PDFOutputSession(store: PDFTemporaryStore(root: root.appending(path: "work"))),
            consent: consent)
        let model = workspace.model(for: .merge)
        model.add(inputs)
        for _ in 0..<400 where model.isReading { try await Task.sleep(for: .milliseconds(25)) }
        #expect(model.canStart)
        model.start()
        for _ in 0..<400 where model.isWorking { try await Task.sleep(for: .milliseconds(25)) }
        let result = try #require(model.result)
        let evidence = try #require(result.replacementEvidence)
        #expect(evidence.sourceIdentities.count == 2)
        #expect(evidence.sourceIdentities.allSatisfy { $0 != nil })
        #expect(evidence.sourceDigests == (try inputs.map { try PDFReplacement.digest($0) }))
        #expect(evidence.outputDigest == (try PDFReplacement.digest(result.url)))
        #expect(model.replaceableDocuments.map(\.url) == inputs)
        await workspace.cancelAllAndWait()
    }
}
