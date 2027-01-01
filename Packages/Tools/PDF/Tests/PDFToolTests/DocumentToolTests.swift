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
        #expect(
            PDFAction.allCases.map(\.id) == [
                "lock", "unlock", "merge", "extract", "rotate", "compress", "ocr", "organize",
                "split", "imagesToPDF", "pdfToImages", "docToPDF", "watermark", "pageNumbers", "sign", "redact",
                "compare", "fillForm", "batchOCR", "extractTables", "outlineEditor", "pageLayout",
            ])
        #expect(
            PDFAction.allCases.map(\.systemImage) == [
                "lock.fill", "lock.open.fill", "doc.on.doc.fill", "doc.badge.plus", "rotate.right.fill",
                "arrow.down.circle.fill", "doc.text.viewfinder", "rectangle.grid.2x2",
                "rectangle.split.2x1.fill", "photo.on.rectangle.angled", "photo.stack.fill",
                "doc.richtext.fill", "drop.triangle.fill", "number.square.fill", "signature", "eye.slash.fill",
                "doc.on.doc.fill", "list.bullet.clipboard.fill", "text.viewfinder", "tablecells.fill",
                "list.bullet.indent", "rectangle.grid.2x2.fill",
            ])
        #expect(
            PDFAction.allCases.map(\.title) == [
                "Lock", "Unlock", "Merge", "Extract Pages", "Rotate Pages", "Compress", "OCR & Text", "Organize Pages",
                "Split PDF", "Images to PDF", "PDF to Images", "Docs to PDF", "Watermark", "Page Numbers",
                "Sign & Stamp", "Redact Text", "Compare PDFs", "Fill Form", "Batch Vision OCR", "Extract Tables",
                "Outline & Chapters", "N-Up & Auto-Crop",
            ])
        #expect(PDFAction.extract.sidebarPage.id == "extract")
        #expect(PDFAction.compare.sidebarPage.id == "compare")
        #expect(PDFAction.fillForm.sidebarPage.id == "fillForm")
        #expect(PDFAction.batchOCR.sidebarPage.id == "batchOCR")
        #expect(PDFAction.extractTables.sidebarPage.id == "extractTables")
        #expect(PDFAction.outlineEditor.sidebarPage.id == "outlineEditor")
        #expect(PDFAction.pageLayout.sidebarPage.id == "pageLayout")
        #expect(PDFAction.extract.primaryTitle(documents: 1, pages: 1) == "Extract 1 Page")
        #expect(PDFAction.merge.primaryTitle(documents: 3, pages: 0) == "Merge 3 PDFs")
        #expect(PDFAction.compress.primaryTitle(documents: 1, pages: 0) == "Compress PDF")
        #expect(PDFAction.ocr.primaryTitle(documents: 1, pages: 0) == "Run OCR")
        #expect(PDFAction.organize.primaryTitle(documents: 1, pages: 2) == "Save 2 Pages")
        #expect(PDFAction.compare.primaryTitle(documents: 2, pages: 0) == "Compare PDFs")
        #expect(PDFAction.fillForm.primaryTitle(documents: 1, pages: 0) == "Fill Form")
        #expect(PDFAction.batchOCR.primaryTitle(documents: 2, pages: 0) == "Run Batch OCR")
        #expect(PDFAction.extractTables.primaryTitle(documents: 1, pages: 0) == "Extract Tables")
        #expect(PDFAction.outlineEditor.primaryTitle(documents: 1, pages: 0) == "Save Outline")
        #expect(PDFAction.pageLayout.primaryTitle(documents: 1, pages: 0) == "Export Layout PDF")
    }
}
