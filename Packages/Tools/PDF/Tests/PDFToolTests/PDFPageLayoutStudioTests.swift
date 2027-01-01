import AppCore
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDFTool

struct PDFPageLayoutStudioTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "PDFPageLayoutStudioTests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSyntheticPDF(
        at url: URL,
        pageCount: Int,
        pageSize: CGSize = CGSize(width: 612, height: 792),
        centeredBox: CGRect? = nil,
        blank: Bool = false
    ) throws {
        var box = CGRect(origin: .zero, size: pageSize)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)

        for index in 0..<pageCount {
            var media = box
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)
            ]
            context.beginPDFPage(pageInfo as CFDictionary)
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(box)

            if !blank {
                if let rect = centeredBox {
                    context.setFillColor(CGColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1))
                    context.fill(rect)
                }

                let textX = centeredBox.map { $0.minX + 16 } ?? 72
                let textY = centeredBox.map { $0.midY } ?? (pageSize.height - 96)
                let attributed = NSAttributedString(
                    string: "Slide \(index + 1)",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                            CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1),
                    ]
                )
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: textX, y: textY)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            }

            context.endPDFPage()
        }
        context.closePDF()
    }

    private func partialFiles(in directory: URL) throws -> [String] {
        let entries = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        )
        return entries.map(\.lastPathComponent).filter { $0.contains(".partial-") }
    }

    // MARK: Pure Math & Geometry

    @Test func outputSheetCountCalculatesCeilingAcrossLayouts() {
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 0, layout: .twoUp) == 0)
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: -3, layout: .fourUp) == 0)

        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 6, layout: .oneUp) == 6)
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 6, layout: .twoUp) == 3)
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 5, layout: .twoUp) == 3)
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 6, layout: .fourUp) == 2)
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 4, layout: .fourUp) == 1)
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 6, layout: .sixUp) == 1)
        #expect(PDFPageLayoutEngine.outputSheetCount(inputPages: 7, layout: .sixUp) == 2)
    }

    @Test func paperDimensionsAndOptionsClampSafely() {
        #expect(PDFSheetPaperSize.letter.dimensions(landscape: false) == CGSize(width: 612, height: 792))
        #expect(PDFSheetPaperSize.letter.dimensions(landscape: true) == CGSize(width: 792, height: 612))
        #expect(PDFSheetPaperSize.a4.dimensions(landscape: false) == CGSize(width: 595, height: 842))
        #expect(PDFSheetPaperSize.a4.dimensions(landscape: true) == CGSize(width: 842, height: 595))

        var options = PDFPageLayoutOptions(
            marginPoints: 140,
            gutterPoints: -10,
            cropPaddingPoints: 99
        )
        #expect(options.marginPoints == 72)
        #expect(options.gutterPoints == 0)
        #expect(options.cropPaddingPoints == 36)

        options.marginPoints = -5
        options.gutterPoints = 80
        options.cropPaddingPoints = -4
        #expect(options.marginPoints == 0)
        #expect(options.gutterPoints == 48)
        #expect(options.cropPaddingPoints == 0)
    }

    @Test func cellRectsAreNonOverlappingWithinMarginsAndTopRowFirst() {
        let sheetSize = CGSize(width: 792, height: 612)
        let margin: CGFloat = 24
        let gutter: CGFloat = 12

        for layout in PDFNUpLayout.allCases {
            let rects = PDFPageLayoutEngine.cellRects(
                sheetSize: sheetSize,
                layout: layout,
                margin: margin,
                gutter: gutter
            )
            #expect(rects.count == layout.pagesPerSheet)

            for rect in rects {
                #expect(rect.width > 0)
                #expect(rect.height > 0)
                #expect(rect.minX >= margin - 0.01)
                #expect(rect.maxX <= sheetSize.width - margin + 0.01)
                #expect(rect.minY >= margin - 0.01)
                #expect(rect.maxY <= sheetSize.height - margin + 0.01)
            }

            for lhs in 0..<rects.count {
                for rhs in (lhs + 1)..<rects.count {
                    #expect(!rects[lhs].intersects(rects[rhs]))
                }
            }
        }

        // Verify 4-Up (2×2) top-to-bottom, left-to-right reading order in PDF bottom-left space.
        let fourUp = PDFPageLayoutEngine.cellRects(
            sheetSize: sheetSize,
            layout: .fourUp,
            margin: margin,
            gutter: gutter
        )
        #expect(abs(fourUp[0].minY - fourUp[1].minY) < 0.01)
        #expect(abs(fourUp[2].minY - fourUp[3].minY) < 0.01)
        #expect(fourUp[0].minY > fourUp[2].minY)
        #expect(fourUp[0].minX < fourUp[1].minX)
        #expect(fourUp[2].minX < fourUp[3].minX)
        #expect(abs((fourUp[1].minX - fourUp[0].maxX) - gutter) < 0.01)
        #expect(abs((fourUp[0].minY - fourUp[2].maxY) - gutter) < 0.01)
    }

    @Test func resolveStampTemplateSubstitutesAllTokens() {
        let resolved = PDFPageLayoutEngine.resolveStampTemplate(
            "{title} · Sheet {page} of {total} · {date}",
            title: "Quarterly Deck",
            page: 2,
            total: 5,
            dateString: "Jan 1, 2027"
        )
        #expect(resolved == "Quarterly Deck · Sheet 2 of 5 · Jan 1, 2027")

        let plain = PDFPageLayoutEngine.resolveStampTemplate(
            "Confidential Handout",
            title: "Ignored",
            page: 1,
            total: 1,
            dateString: "Jan 1, 2027"
        )
        #expect(plain == "Confidential Handout")
    }

    // MARK: Smart Margin Auto-Crop

    @Test func detectContentCropBoxFindsTightBoundsAndHandlesBlankPages() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let contentRect = CGRect(x: 180, y: 260, width: 240, height: 220)
        let contentURL = dir.appending(path: "WideMargins.pdf")
        try makeSyntheticPDF(at: contentURL, pageCount: 1, centeredBox: contentRect)

        let document = try #require(PDFDocument(url: contentURL))
        let page = try #require(document.page(at: 0))
        let mediaBox = page.bounds(for: .mediaBox)

        let detected = PDFPageLayoutEngine.detectContentCropBox(for: page, paddingPoints: 8)
        #expect(detected.width < mediaBox.width - 150)
        #expect(detected.height < mediaBox.height - 150)
        #expect(detected.minX <= contentRect.minX + 1)
        #expect(detected.maxX >= contentRect.maxX - 1)
        #expect(detected.minY <= contentRect.minY + 1)
        #expect(detected.maxY >= contentRect.maxY - 1)
        #expect(detected.minX >= mediaBox.minX)
        #expect(detected.maxX <= mediaBox.maxX)
        #expect(detected.minY >= mediaBox.minY)
        #expect(detected.maxY <= mediaBox.maxY)

        // Blank pages safely fall back to the full page bounds.
        let blankURL = dir.appending(path: "Blank.pdf")
        try makeSyntheticPDF(at: blankURL, pageCount: 1, blank: true)
        let blankDoc = try #require(PDFDocument(url: blankURL))
        let blankPage = try #require(blankDoc.page(at: 0))
        let blankDetected = PDFPageLayoutEngine.detectContentCropBox(for: blankPage, paddingPoints: 8)
        #expect(blankDetected == blankPage.bounds(for: .mediaBox))
    }

    // MARK: End-to-End Composition & Preview

    @Test func processComposesTwoUpAndFourUpWithHeadersAutoCropAndCollisionFreeNaming() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "LectureDeck.pdf")
        try makeSyntheticPDF(
            at: sourceURL,
            pageCount: 6,
            centeredBox: CGRect(x: 160, y: 220, width: 280, height: 320)
        )

        let outputDir = dir.appending(path: "Exports", directoryHint: .isDirectory)

        // 1) 6 pages -> 2-Up = 3 sheets, verify progress callback and atomic naming.
        let progressRecorder = ProgressRecorder()
        let twoUpOptions = PDFPageLayoutOptions(
            nUp: .twoUp,
            paperSize: .letter,
            landscape: true,
            marginPoints: 24,
            gutterPoints: 12,
            drawCellBorders: true
        )
        let firstTwoUp = try await PDFPageLayoutEngine.process(
            url: sourceURL,
            options: twoUpOptions,
            outputDirectory: outputDir,
            onProgress: { completed, total in
                await progressRecorder.record(completed: completed, total: total)
            }
        )

        #expect(firstTwoUp.inputPageCount == 6)
        #expect(firstTwoUp.outputSheetCount == 3)
        #expect(firstTwoUp.byteSize > 0)
        #expect(firstTwoUp.outputURL.lastPathComponent == "LectureDeck (2-Up).pdf")
        #expect(try #require(PDFDocument(url: firstTwoUp.outputURL)).pageCount == 3)
        #expect(
            await progressRecorder.events == [
                ProgressEvent(completed: 1, total: 3),
                ProgressEvent(completed: 2, total: 3),
                ProgressEvent(completed: 3, total: 3),
            ]
        )
        #expect(try partialFiles(in: outputDir).isEmpty)

        // 2) Collision-free -2 suffix on repeat export; original and first output stay intact.
        let secondTwoUp = try await PDFPageLayoutEngine.process(
            url: sourceURL,
            options: twoUpOptions,
            outputDirectory: outputDir
        )
        #expect(secondTwoUp.outputURL.lastPathComponent == "LectureDeck (2-Up)-2.pdf")
        #expect(FileManager.default.fileExists(atPath: firstTwoUp.outputURL.path))
        #expect(FileManager.default.fileExists(atPath: secondTwoUp.outputURL.path))
        #expect(try #require(PDFDocument(url: sourceURL)).pageCount == 6)
        #expect(try partialFiles(in: outputDir).isEmpty)

        // 3) 6 pages -> 4-Up = 2 sheets with auto-crop + vector header & footer stamps.
        let fourUpOptions = PDFPageLayoutOptions(
            nUp: .fourUp,
            paperSize: .a4,
            landscape: true,
            marginPoints: 24,
            gutterPoints: 12,
            drawCellBorders: true,
            autoCropMargins: true,
            cropPaddingPoints: 10,
            headerText: "{title} Handout",
            footerText: "Sheet {page} of {total}"
        )
        let fourUpResult = try await PDFPageLayoutEngine.process(
            url: sourceURL,
            options: fourUpOptions,
            outputDirectory: outputDir
        )
        #expect(fourUpResult.inputPageCount == 6)
        #expect(fourUpResult.outputSheetCount == 2)
        #expect(fourUpResult.outputURL.lastPathComponent == "LectureDeck (4-Up).pdf")

        let fourUpDoc = try #require(PDFDocument(url: fourUpResult.outputURL))
        #expect(fourUpDoc.pageCount == 2)
        let sheetOneText = fourUpDoc.page(at: 0)?.string ?? ""
        let sheetTwoText = fourUpDoc.page(at: 1)?.string ?? ""
        #expect(sheetOneText.contains("LectureDeck Handout"))
        #expect(sheetOneText.contains("Sheet 1 of 2"))
        #expect(sheetTwoText.contains("Sheet 2 of 2"))
        #expect(try partialFiles(in: outputDir).isEmpty)
    }

    @Test func renderPreviewSheetRespectsOrientationAndMaxDimension() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "PreviewDeck.pdf")
        try makeSyntheticPDF(at: sourceURL, pageCount: 4)

        let landscapeImage = try await PDFPageLayoutEngine.renderPreviewSheet(
            url: sourceURL,
            sheetIndex: 0,
            options: PDFPageLayoutOptions(nUp: .twoUp, paperSize: .letter, landscape: true),
            maxDimension: 480
        )
        #expect(landscapeImage.width > landscapeImage.height)
        #expect(max(landscapeImage.width, landscapeImage.height) <= 480)

        let portraitImage = try await PDFPageLayoutEngine.renderPreviewSheet(
            url: sourceURL,
            sheetIndex: 0,
            options: PDFPageLayoutOptions(nUp: .fourUp, paperSize: .a4, landscape: false),
            maxDimension: 480
        )
        #expect(portraitImage.height > portraitImage.width)
        #expect(max(portraitImage.width, portraitImage.height) <= 480)
    }

    @Test func missingFileThrowsUnreadableError() async {
        let missingURL = FileManager.default.temporaryDirectory.appending(
            path: "MissingLayout-\(UUID().uuidString).pdf"
        )
        #expect(throws: PDFPageLayoutError.unreadablePDF) {
            _ = try PDFPageLayoutEngine.inspect(url: missingURL)
        }
        await #expect(throws: PDFPageLayoutError.unreadablePDF) {
            _ = try await PDFPageLayoutEngine.renderPreviewSheet(
                url: missingURL,
                options: PDFPageLayoutOptions()
            )
        }
    }

    // MARK: ViewModel, RecentOutputsStore & RelaunchGate Integration

    @MainActor
    @Test func viewModelLoadsPaginatesAndExportsWithRecentOutputsAndRelaunchGate() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "Seminar.pdf")
        try makeSyntheticPDF(at: sourceURL, pageCount: 6)

        let gate = RelaunchGate()
        let coordinator = PDFWorkCoordinator(relaunchGate: gate)
        let suite = "PDFPageLayoutStudioTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recent = RecentOutputsStore(defaults: defaults)

        let model = PDFPageLayoutStudioViewModel(coordinator: coordinator, recentOutputs: recent)
        model.loadPDF(sourceURL)

        for _ in 0..<200 where model.isLoading || model.isRenderingPreview {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(!model.isLoading)
        #expect(model.inputPageCount == 6)
        #expect(model.outputSheetCount == 3)
        #expect(model.previewSheetIndex == 0)
        #expect(model.previewImage != nil)
        #expect(model.canExport)

        // Sheet pagination clamps within 0..<outputSheetCount.
        model.nextSheet()
        #expect(model.previewSheetIndex == 1)
        model.nextSheet()
        #expect(model.previewSheetIndex == 2)
        model.nextSheet()
        #expect(model.previewSheetIndex == 2)

        // Switching to 4-Up shrinks outputSheetCount to 2 and clamps previewSheetIndex to 1.
        model.options.nUp = .fourUp
        #expect(model.outputSheetCount == 2)
        #expect(model.previewSheetIndex == 1)

        model.previousSheet()
        #expect(model.previewSheetIndex == 0)
        model.previousSheet()
        #expect(model.previewSheetIndex == 0)

        for _ in 0..<200 where model.isRenderingPreview {
            try await Task.sleep(for: .milliseconds(25))
        }

        let exportDir = dir.appending(path: "Out", directoryHint: .isDirectory)
        model.options.footerText = "Sheet {page} of {total}"
        model.export(to: exportDir)

        for _ in 0..<200 where model.isExporting {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(!model.isExporting)
        #expect(!gate.isBusy)
        #expect(model.errorMessage == nil)

        let result = try #require(model.lastResult)
        #expect(result.inputPageCount == 6)
        #expect(result.outputSheetCount == 2)
        #expect(FileManager.default.fileExists(atPath: result.outputURL.path))
        #expect(try partialFiles(in: exportDir).isEmpty)
        #expect(recent.entries.count == 1)
        #expect(recent.entries.first?.outputPaths == [result.outputURL.path(percentEncoded: false)])

        model.clear()
        #expect(model.sourceURL == nil)
        #expect(model.inputPageCount == 0)
        #expect(model.previewImage == nil)
        #expect(model.lastResult == nil)
    }
}

private struct ProgressEvent: Equatable, Sendable {
    let completed: Int
    let total: Int
}

private actor ProgressRecorder {
    private(set) var events: [ProgressEvent] = []

    func record(completed: Int, total: Int) {
        events.append(ProgressEvent(completed: completed, total: total))
    }
}
