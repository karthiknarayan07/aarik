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
    @Test func aNewCopyWaitsUntilThePreviousResultIsExplicitlyDiscarded() {
        #expect(
            PDFCopyPolicy.canStart(
                inputCount: 1, isMerge: false, isWorking: false, acknowledged: true, hasResult: false))
        #expect(
            !PDFCopyPolicy.canStart(
                inputCount: 1, isMerge: false, isWorking: false, acknowledged: true, hasResult: true))
        #expect(
            !PDFCopyPolicy.canStart(
                inputCount: 1, isMerge: true, isWorking: false, acknowledged: true, hasResult: false))
        #expect(
            !PDFCopyPolicy.canStart(
                inputCount: 1, isMerge: false, isWorking: true, acknowledged: true, hasResult: false))
        #expect(
            !PDFCopyPolicy.canStart(
                inputCount: 1, isMerge: false, isWorking: false, acknowledged: false, hasResult: false))
    }

}
