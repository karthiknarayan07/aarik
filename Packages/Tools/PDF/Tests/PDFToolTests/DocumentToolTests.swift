import AppCore
import Foundation
import Testing
@testable import PDFTool

struct DocumentToolTests {
    @Test func isOfferedOnBothPlatformsAndAcceptsPDFsOnly() {
        let tool = DocumentTool()
        #expect(ToolRegistry.tools(for: .macOS, from: [tool]).map(\.id) == ["pdf"])
        #expect(ToolRegistry.tools(for: .iOS, from: [tool]).map(\.id) == ["pdf"])
        #expect(tool.accepts(.file(URL(filePath: "/tmp/example.PDF"))))
        #expect(!tool.accepts(.file(URL(filePath: "/tmp/example.mov"))))
        #expect(!tool.accepts(.photosAsset(identifier: "test", isVideo: false)))
    }
    @Test func aNewCopyWaitsUntilThePreviousResultIsStartedOver() {
        #expect(
            PDFCopyPolicy.canStart(inputCount: 1, isMerge: false, isWorking: false, hasResult: false, inputsReady: true)
        )
        #expect(
            !PDFCopyPolicy.canStart(inputCount: 1, isMerge: false, isWorking: false, hasResult: true, inputsReady: true)
        )
        #expect(
            !PDFCopyPolicy.canStart(inputCount: 1, isMerge: true, isWorking: false, hasResult: false, inputsReady: true)
        )
        #expect(
            !PDFCopyPolicy.canStart(inputCount: 1, isMerge: false, isWorking: true, hasResult: false, inputsReady: true)
        )
        #expect(
            !PDFCopyPolicy.canStart(
                inputCount: 1, isMerge: false, isWorking: false, hasResult: false, inputsReady: false))
    }

    @Test func everyActionHasAColourfulSymbolAndASidebarPage() {
        #expect(PDFAction.allCases.map(\.id) == ["lock", "unlock", "merge", "extract", "rotate"])
        #expect(
            PDFAction.allCases.map(\.systemImage) == [
                "lock.fill", "lock.open.fill", "doc.on.doc.fill", "doc.badge.plus", "rotate.right.fill",
            ])
        #expect(PDFAction.allCases.map(\.title) == ["Lock", "Unlock", "Merge", "Extract Pages", "Rotate Pages"])
        #expect(PDFAction.extract.sidebarPage.id == "extract")
        #expect(PDFAction.extract.primaryTitle(documents: 1, pages: 1) == "Extract 1 Page")
        #expect(PDFAction.merge.primaryTitle(documents: 3, pages: 0) == "Merge 3 PDFs")
    }
}
