import AppCore
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDFTool

struct PDFPageOrganizerTests {
    private struct PageFixture {
        let label: String
        let mediaBox: CGRect
        let cropBox: CGRect?
        let initialRotation: Int

        init(
            label: String,
            mediaBox: CGRect = CGRect(x: 0, y: 0, width: 300, height: 400),
            cropBox: CGRect? = nil,
            initialRotation: Int = 0
        ) {
            self.label = label
            self.mediaBox = mediaBox
            self.cropBox = cropBox
            self.initialRotation = initialRotation
        }
    }

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "PDFOrganizerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makePDF(at url: URL, fixtures: [PageFixture]) throws {
        var firstBox = fixtures.first?.mediaBox ?? CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = try #require(CGContext(url as CFURL, mediaBox: &firstBox, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)

        for fixture in fixtures {
            var media = fixture.mediaBox
            var pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)
            ]
            if var crop = fixture.cropBox {
                pageInfo[kCGPDFContextCropBox] = Data(bytes: &crop, count: MemoryLayout<CGRect>.size)
            }
            context.beginPDFPage(pageInfo as CFDictionary)
            let attributed = NSAttributedString(
                string: fixture.label,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
            )
            context.textPosition = CGPoint(x: 24, y: fixture.mediaBox.height / 2)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            context.endPDFPage()
        }
        context.closePDF()

        if fixtures.contains(where: { $0.initialRotation != 0 }) {
            let document = try #require(PDFDocument(url: url))
            for (index, fixture) in fixtures.enumerated() where fixture.initialRotation != 0 {
                document.page(at: index)?.rotation = fixture.initialRotation
            }
            #expect(document.write(to: url))
        }
    }

    @Test func pageSpecNormalizesRotationsToQuarterTurns() {
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 0).rotationDegrees == 0)
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 90).rotationDegrees == 90)
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 180).rotationDegrees == 180)
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 270).rotationDegrees == 270)
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 360).rotationDegrees == 0)
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: -90).rotationDegrees == 270)
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: -180).rotationDegrees == 180)
        #expect(PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 450).rotationDegrees == 90)

        var spec = PDFPageSpec(sourcePageIndex: 2)
        spec.rotateClockwise()
        #expect(spec.rotationDegrees == 90)
        spec.rotateClockwise()
        #expect(spec.rotationDegrees == 180)
        spec.rotateClockwise()
        #expect(spec.rotationDegrees == 270)
        spec.rotateClockwise()
        #expect(spec.rotationDegrees == 0)

        spec.rotationDegrees = -90
        #expect(spec.rotationDegrees == 270)
    }

    @Test func loadPageCountReadsValidPDFsAndRejectsBadOrLockedFiles() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let valid = dir.appending(path: "Sample.pdf")
        try makePDF(
            at: valid,
            fixtures: [
                PageFixture(label: "One"),
                PageFixture(label: "Two"),
                PageFixture(label: "Three"),
            ])
        #expect(try PDFPageOrganizer.loadPageCount(of: valid) == 3)

        let junk = dir.appending(path: "Corrupt.pdf")
        try Data("not a pdf".utf8).write(to: junk)
        #expect(throws: PDFPageOrganizerError.unreadableSource("Corrupt.pdf")) {
            _ = try PDFPageOrganizer.loadPageCount(of: junk)
        }

        let missing = dir.appending(path: "Missing.pdf")
        #expect(throws: PDFPageOrganizerError.unreadableSource("Missing.pdf")) {
            _ = try PDFPageOrganizer.loadPageCount(of: missing)
        }

        let locked = dir.appending(path: "Locked.pdf")
        try PDFProcessor.run(inputs: [valid], output: locked, operation: .protect("secret"))
        #expect(throws: PDFPageOrganizerError.lockedSource("Locked.pdf")) {
            _ = try PDFPageOrganizer.loadPageCount(of: locked)
        }
    }

    @Test func renderThumbnailRespectsAspectRatioAndRotation() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Portrait.pdf")
        try makePDF(
            at: source,
            fixtures: [PageFixture(label: "Tall", mediaBox: CGRect(x: 0, y: 0, width: 200, height: 400))]
        )

        let upright = try #require(
            PDFPageOrganizer.renderThumbnail(of: source, pageIndex: 0, rotationDegrees: 0, maxDimension: 200))
        #expect(upright.height == 200)
        #expect(upright.width == 100)

        let turned90 = try #require(
            PDFPageOrganizer.renderThumbnail(of: source, pageIndex: 0, rotationDegrees: 90, maxDimension: 200))
        #expect(turned90.width == 200)
        #expect(turned90.height == 100)

        let turned180 = try #require(
            PDFPageOrganizer.renderThumbnail(of: source, pageIndex: 0, rotationDegrees: 180, maxDimension: 200))
        #expect(turned180.height == 200)
        #expect(turned180.width == 100)

        let turned270 = try #require(
            PDFPageOrganizer.renderThumbnail(of: source, pageIndex: 0, rotationDegrees: 270, maxDimension: 200))
        #expect(turned270.width == 200)
        #expect(turned270.height == 100)

        #expect(
            PDFPageOrganizer.renderThumbnail(of: source, pageIndex: -1, rotationDegrees: 0, maxDimension: 200) == nil)
        #expect(
            PDFPageOrganizer.renderThumbnail(of: source, pageIndex: 5, rotationDegrees: 0, maxDimension: 200) == nil)
        #expect(
            PDFPageOrganizer.renderThumbnail(of: source, pageIndex: 0, rotationDegrees: 0, maxDimension: 0) == nil)
    }

    @Test func reorderPagesPreservesTextBoxesAndOriginalFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Deck.pdf")
        let outDir = dir.appending(path: "Out", directoryHint: .isDirectory)
        let crop = CGRect(x: 10, y: 20, width: 260, height: 340)
        try makePDF(
            at: source,
            fixtures: [
                PageFixture(label: "ALPHA", mediaBox: CGRect(x: 0, y: 0, width: 300, height: 400), cropBox: crop),
                PageFixture(label: "BRAVO", mediaBox: CGRect(x: 0, y: 0, width: 320, height: 420)),
                PageFixture(label: "CHARLIE", mediaBox: CGRect(x: 0, y: 0, width: 340, height: 440)),
                PageFixture(label: "DELTA", mediaBox: CGRect(x: 0, y: 0, width: 360, height: 460)),
            ])
        let originalBytes = try Data(contentsOf: source)

        let specs = [
            PDFPageSpec(sourcePageIndex: 3),
            PDFPageSpec(sourcePageIndex: 0),
            PDFPageSpec(sourcePageIndex: 2),
            PDFPageSpec(sourcePageIndex: 1),
        ]
        let outputURL = try PDFPageOrganizer.buildOrganizedPDF(
            source: source, pages: specs, outputDirectory: outDir)

        #expect(outputURL.lastPathComponent == "Deck-organized.pdf")
        let organized = try #require(PDFDocument(url: outputURL))
        #expect(organized.pageCount == 4)
        #expect(organized.page(at: 0)?.string?.contains("DELTA") == true)
        #expect(organized.page(at: 1)?.string?.contains("ALPHA") == true)
        #expect(organized.page(at: 2)?.string?.contains("CHARLIE") == true)
        #expect(organized.page(at: 3)?.string?.contains("BRAVO") == true)

        let alphaPage = try #require(organized.page(at: 1))
        #expect(alphaPage.bounds(for: .mediaBox) == CGRect(x: 0, y: 0, width: 300, height: 400))
        #expect(alphaPage.bounds(for: .cropBox) == crop)

        #expect(try Data(contentsOf: source) == originalBytes)
    }

    @Test func rotationsPreserveQuarterTurnsAndAccumulateOverExistingRotation() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fresh = dir.appending(path: "Fresh.pdf")
        try makePDF(
            at: fresh,
            fixtures: [
                PageFixture(label: "P1"),
                PageFixture(label: "P2"),
                PageFixture(label: "P3"),
                PageFixture(label: "P4"),
            ])

        let outDir = dir.appending(path: "Out", directoryHint: .isDirectory)
        let rotatedURL = try PDFPageOrganizer.buildOrganizedPDF(
            source: fresh,
            pages: [
                PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 0),
                PDFPageSpec(sourcePageIndex: 1, rotationDegrees: 90),
                PDFPageSpec(sourcePageIndex: 2, rotationDegrees: 180),
                PDFPageSpec(sourcePageIndex: 3, rotationDegrees: 270),
            ],
            outputDirectory: outDir)

        let rotatedDoc = try #require(PDFDocument(url: rotatedURL))
        #expect((0..<4).map { rotatedDoc.page(at: $0)?.rotation } == [0, 90, 180, 270])

        let preRotated = dir.appending(path: "PreRotated.pdf")
        try makePDF(
            at: preRotated,
            fixtures: [
                PageFixture(label: "R0", initialRotation: 0),
                PageFixture(label: "R90", initialRotation: 90),
                PageFixture(label: "R180", initialRotation: 180),
                PageFixture(label: "R270", initialRotation: 270),
            ])

        let cumulativeURL = try PDFPageOrganizer.buildOrganizedPDF(
            source: preRotated,
            pages: [
                PDFPageSpec(sourcePageIndex: 0, rotationDegrees: 90),
                PDFPageSpec(sourcePageIndex: 1, rotationDegrees: 90),
                PDFPageSpec(sourcePageIndex: 2, rotationDegrees: 180),
                PDFPageSpec(sourcePageIndex: 3, rotationDegrees: 270),
            ],
            outputDirectory: outDir)

        let cumulativeDoc = try #require(PDFDocument(url: cumulativeURL))
        #expect((0..<4).map { cumulativeDoc.page(at: $0)?.rotation } == [90, 180, 0, 180])
        let sourceDoc = try #require(PDFDocument(url: preRotated))
        #expect((0..<4).map { sourceDoc.page(at: $0)?.rotation } == [0, 90, 180, 270])
    }

    @Test func subsetExtractionExportsSelectedPagesWithCustomSuffix() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Contract.pdf")
        try makePDF(
            at: source,
            fixtures: (1...5).map { PageFixture(label: "SECTION-\($0)") }
        )

        let outDir = dir.appending(path: "Out", directoryHint: .isDirectory)
        let extractedURL = try PDFPageOrganizer.buildOrganizedPDF(
            source: source,
            pages: [
                PDFPageSpec(sourcePageIndex: 4, rotationDegrees: 90),
                PDFPageSpec(sourcePageIndex: 1, rotationDegrees: 270),
            ],
            outputDirectory: outDir,
            fileNameSuffix: "extracted")

        #expect(extractedURL.lastPathComponent == "Contract-extracted.pdf")
        let extracted = try #require(PDFDocument(url: extractedURL))
        #expect(extracted.pageCount == 2)
        #expect(extracted.page(at: 0)?.string?.contains("SECTION-5") == true)
        #expect(extracted.page(at: 0)?.rotation == 90)
        #expect(extracted.page(at: 1)?.string?.contains("SECTION-2") == true)
        #expect(extracted.page(at: 1)?.rotation == 270)
        #expect(PDFDocument(url: source)?.pageCount == 5)
    }

    @Test func emptyPagesAndInvalidIndexesThrowDescriptiveErrors() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Notes.pdf")
        try makePDF(at: source, fixtures: [PageFixture(label: "One"), PageFixture(label: "Two")])
        let outDir = dir.appending(path: "Out", directoryHint: .isDirectory)

        #expect(throws: PDFPageOrganizerError.emptyPages) {
            _ = try PDFPageOrganizer.buildOrganizedPDF(source: source, pages: [], outputDirectory: outDir)
        }
        #expect(!FileManager.default.fileExists(atPath: outDir.path))

        #expect(throws: PDFPageOrganizerError.pageOutOfRange(index: 5, pageCount: 2)) {
            _ = try PDFPageOrganizer.buildOrganizedPDF(
                source: source,
                pages: [PDFPageSpec(sourcePageIndex: 5)],
                outputDirectory: outDir)
        }
    }

    @Test func nonOverwritingCollisionNamingPreservesEveryPriorOutput() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Report.pdf")
        try makePDF(
            at: source,
            fixtures: [
                PageFixture(label: "One"),
                PageFixture(label: "Two"),
                PageFixture(label: "Three"),
            ])

        let first = try PDFPageOrganizer.buildOrganizedPDF(
            source: source,
            pages: [PDFPageSpec(sourcePageIndex: 0), PDFPageSpec(sourcePageIndex: 1), PDFPageSpec(sourcePageIndex: 2)],
            outputDirectory: dir)
        let second = try PDFPageOrganizer.buildOrganizedPDF(
            source: source,
            pages: [PDFPageSpec(sourcePageIndex: 2), PDFPageSpec(sourcePageIndex: 0)],
            outputDirectory: dir)
        let third = try PDFPageOrganizer.buildOrganizedPDF(
            source: source,
            pages: [PDFPageSpec(sourcePageIndex: 1)],
            outputDirectory: dir)

        #expect(first.lastPathComponent == "Report-organized.pdf")
        #expect(second.lastPathComponent == "Report-organized-2.pdf")
        #expect(third.lastPathComponent == "Report-organized-3.pdf")
        #expect(PDFDocument(url: first)?.pageCount == 3)
        #expect(PDFDocument(url: second)?.pageCount == 2)
        #expect(PDFDocument(url: third)?.pageCount == 1)

        // Empty suffix targeting the same folder must never overwrite the source PDF.
        let sameNameCandidate = try PDFPageOrganizer.buildOrganizedPDF(
            source: source,
            pages: [PDFPageSpec(sourcePageIndex: 0)],
            outputDirectory: dir,
            fileNameSuffix: "")
        #expect(sameNameCandidate.lastPathComponent == "Report-2.pdf")
        #expect(PDFDocument(url: source)?.pageCount == 3)
        #expect(PDFDocument(url: sameNameCandidate)?.pageCount == 1)
    }

    @MainActor
    @Test func viewModelBulkOperationsAndExportReleaseRelaunchGate() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Manual.pdf")
        let outDir = dir.appending(path: "Exports", directoryHint: .isDirectory)
        try makePDF(
            at: source,
            fixtures: (1...4).map { PageFixture(label: "MANUAL-\($0)") }
        )

        let gate = RelaunchGate()
        let coordinator = PDFWorkCoordinator(relaunchGate: gate)
        let model = PDFPageOrganizerViewModel(coordinator: coordinator)

        model.loadPDF(source)
        for _ in 0..<200 where model.isLoadingPages {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.originalPageCount == 4)
        #expect(model.pages.map(\.sourcePageIndex) == [0, 1, 2, 3])

        model.selectOdd()
        #expect(model.selectedPages.map(\.sourcePageIndex) == [0, 2])
        model.selectEven()
        #expect(model.selectedPages.map(\.sourcePageIndex) == [1, 3])
        model.invertSelection()
        #expect(model.selectedPages.map(\.sourcePageIndex) == [0, 2])

        model.rotateSelected()
        #expect(model.pages.map(\.rotationDegrees) == [90, 0, 90, 0])

        let firstID = try #require(model.pages.first?.id)
        model.movePageRight(firstID)
        #expect(model.pages.map(\.sourcePageIndex) == [1, 0, 2, 3])
        model.movePageLeft(firstID)
        #expect(model.pages.map(\.sourcePageIndex) == [0, 1, 2, 3])

        model.extractSelected(to: outDir)
        for _ in 0..<200 where model.isExporting {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let extracted = try #require(model.exportResult)
        #expect(extracted.kind == .extractSelected)
        #expect(extracted.pageCount == 2)
        #expect(PDFDocument(url: extracted.url)?.pageCount == 2)
        #expect(!gate.hasIndependentWork)

        model.deleteSelected()
        #expect(model.pages.map(\.sourcePageIndex) == [1, 3])
        #expect(model.selectedIDs.isEmpty)

        model.saveOrganizedPDF(to: outDir)
        for _ in 0..<200 where model.isExporting {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let saved = try #require(model.exportResult)
        #expect(saved.kind == .saveOrganized)
        #expect(saved.pageCount == 2)
        #expect(PDFDocument(url: saved.url)?.pageCount == 2)
        #expect(!gate.hasIndependentWork)

        model.reset()
        #expect(model.pages.map(\.sourcePageIndex) == [0, 1, 2, 3])
        #expect(model.pages.allSatisfy { $0.rotationDegrees == 0 })
        await coordinator.cancelAllAndWait()
    }
}
