import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDFTool

struct PDFOutlineEditorTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "PDFOutlineEditorTests-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTextPDF(at url: URL, pages: [[String]]) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)

        for lines in pages {
            var media = box
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)
            ]
            context.beginPDFPage(pageInfo as CFDictionary)
            var y: CGFloat = 720
            for line in lines {
                let attributed = NSAttributedString(
                    string: line,
                    attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
                )
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: 54, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
                y -= 28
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

    // MARK: Model Invariants & Sanitization

    @Test func outlineItemClampsLevelAndPageIndex() {
        var item = PDFOutlineItem(title: "Intro", pageIndex: -5, level: 9)
        #expect(item.pageIndex == 0)
        #expect(item.level == 4)

        item.level = -2
        #expect(item.level == 0)

        item.level = 12
        #expect(item.level == 4)

        item.pageIndex = -1
        #expect(item.pageIndex == 0)
    }

    @Test func sanitizeFileComponentRemovesUnsafeCharactersAndUsesFallback() {
        #expect(
            PDFOutlineEditor.sanitizeFileComponent("Chapter 1: Scope / Goals", fallback: "Chapter 1")
                == "Chapter 1- Scope - Goals"
        )
        #expect(
            PDFOutlineEditor.sanitizeFileComponent("   .hidden   ", fallback: "Fallback")
                == "hidden"
        )
        #expect(
            PDFOutlineEditor.sanitizeFileComponent("   ", fallback: "Chapter 1")
                == "Chapter 1"
        )
    }

    // MARK: Chapter Ranges

    @Test func chapterRangesHandlesFrontMatterSortingDuplicatesAndEmpty() {
        #expect(PDFOutlineEditor.chapterRanges(from: [], totalPages: 6, includeFrontMatter: false).isEmpty)
        #expect(PDFOutlineEditor.chapterRanges(from: [], totalPages: 6, includeFrontMatter: true).isEmpty)

        let unsortedWithDuplicates = [
            PDFOutlineItem(title: "Chapter 2: Methods", pageIndex: 5, level: 0),
            PDFOutlineItem(title: "Chapter 1: Intro", pageIndex: 2, level: 0),
            PDFOutlineItem(title: "Duplicate On Page 3", pageIndex: 2, level: 0),
            PDFOutlineItem(title: "1.1 Subheading", pageIndex: 3, level: 1),
            PDFOutlineItem(title: "Out Of Bounds", pageIndex: 12, level: 0),
        ]

        let withoutFrontMatter = PDFOutlineEditor.chapterRanges(
            from: unsortedWithDuplicates,
            totalPages: 8,
            includeFrontMatter: false
        )
        #expect(withoutFrontMatter.count == 2)
        #expect(withoutFrontMatter[0].title == "Chapter 1: Intro")
        #expect(withoutFrontMatter[0].startPage == 2)
        #expect(withoutFrontMatter[0].endPage == 4)
        #expect(withoutFrontMatter[0].pageCount == 3)
        #expect(withoutFrontMatter[0].pageSpanDescription == "pp. 3–5")

        #expect(withoutFrontMatter[1].title == "Chapter 2: Methods")
        #expect(withoutFrontMatter[1].startPage == 5)
        #expect(withoutFrontMatter[1].endPage == 7)
        #expect(withoutFrontMatter[1].pageCount == 3)
        #expect(withoutFrontMatter[1].pageSpanDescription == "pp. 6–8")

        let withFrontMatter = PDFOutlineEditor.chapterRanges(
            from: unsortedWithDuplicates,
            totalPages: 8,
            includeFrontMatter: true
        )
        #expect(withFrontMatter.count == 3)
        #expect(withFrontMatter[0].title == "Front Matter")
        #expect(withFrontMatter[0].startPage == 0)
        #expect(withFrontMatter[0].endPage == 1)
        #expect(withFrontMatter[0].pageCount == 2)
        #expect(withFrontMatter[1].title == "Chapter 1: Intro")
        #expect(withFrontMatter[2].title == "Chapter 2: Methods")

        let startsAtPageZero = [
            PDFOutlineItem(title: "Cover", pageIndex: 0, level: 0),
            PDFOutlineItem(title: "Body", pageIndex: 1, level: 0),
        ]
        let noExtraFrontMatter = PDFOutlineEditor.chapterRanges(
            from: startsAtPageZero,
            totalPages: 4,
            includeFrontMatter: true
        )
        #expect(noExtraFrontMatter.map(\.title) == ["Cover", "Body"])
        #expect(noExtraFrontMatter[0].pageSpanDescription == "p. 1")
    }

    // MARK: Markdown TOC

    @Test func renderMarkdownTOCPreservesMultiLevelIndentationAndOneBasedPages() {
        #expect(PDFOutlineEditor.renderMarkdownTOC([]).isEmpty)

        let items = [
            PDFOutlineItem(title: "Part 1: Foundations", pageIndex: 0, level: 0),
            PDFOutlineItem(title: "1.1 Overview", pageIndex: 1, level: 1),
            PDFOutlineItem(title: "1.1.1 Motivation", pageIndex: 2, level: 2),
            PDFOutlineItem(title: "Part 2: Implementation", pageIndex: 4, level: 0),
        ]

        let expected = [
            "- Part 1: Foundations (p. 1)",
            "  - 1.1 Overview (p. 2)",
            "    - 1.1.1 Motivation (p. 3)",
            "- Part 2: Implementation (p. 5)",
        ]
        .joined(separator: "\n")

        #expect(PDFOutlineEditor.renderMarkdownTOC(items) == expected)
    }

    // MARK: Auto-Detect Headings

    @Test func autoDetectHeadingsFindsStructuredHeadingsAcrossFourPages() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appending(path: "Manual.pdf")
        try makeTextPDF(
            at: pdfURL,
            pages: [
                [
                    "Chapter 1: Getting Started",
                    "This introductory paragraph explains how the offline handbook is structured across four pages.",
                ],
                [
                    "1.1 Core Concepts",
                    "Every document stays on your device without network calls or cloud uploads.",
                    "1.2 Data Flow",
                    "Changes are written to a hidden sibling file and verified before moving into place.",
                ],
                [
                    "Section 2: Daily Workflow",
                    "Review bookmarks, adjust nesting levels, and export clean chapters when ready.",
                ],
                [
                    "Part 2: Reference Guide",
                    "Additional notes and formatting rules follow on the concluding page.",
                ],
            ]
        )

        let detected = try PDFOutlineEditor.autoDetectHeadings(in: pdfURL, maxLevel: 1)
        #expect(detected.map(\.title) == [
            "Chapter 1: Getting Started",
            "1.1 Core Concepts",
            "1.2 Data Flow",
            "Section 2: Daily Workflow",
            "Part 2: Reference Guide",
        ])
        #expect(detected.map(\.pageIndex) == [0, 1, 1, 2, 3])
        #expect(detected.map(\.level) == [0, 1, 1, 1, 0])

        let topLevelOnly = try PDFOutlineEditor.autoDetectHeadings(in: pdfURL, maxLevel: 0)
        #expect(topLevelOnly.map(\.title) == [
            "Chapter 1: Getting Started",
            "Part 2: Reference Guide",
        ])
        #expect(topLevelOnly.map(\.level) == [0, 0])
    }

    @Test func autoDetectHeadingsDetectsStandaloneShortTitleLine() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appending(path: "Brief.pdf")
        try makeTextPDF(
            at: pdfURL,
            pages: [
                [
                    "Executive Summary",
                    "This paragraph contains a full sentence describing annual performance across regions.",
                ]
            ]
        )

        let detected = try PDFOutlineEditor.autoDetectHeadings(in: pdfURL, maxLevel: 1)
        #expect(detected.count == 1)
        #expect(detected[0].title == "Executive Summary")
        #expect(detected[0].pageIndex == 0)
        #expect(detected[0].level == 0)
    }

    // MARK: Save With Outline Round-Trip

    @Test func saveWithOutlineRoundTripsViaInspectAndAvoidsCollisions() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "Handbook.pdf")
        try makeTextPDF(
            at: sourceURL,
            pages: [
                ["Cover Page"],
                ["Chapter 1"],
                ["Subtopic A"],
                ["Chapter 2"],
            ]
        )

        let outlineItems = [
            PDFOutlineItem(title: "Cover", pageIndex: 0, level: 0),
            PDFOutlineItem(title: "Chapter 1", pageIndex: 1, level: 0),
            PDFOutlineItem(title: "Subtopic A", pageIndex: 2, level: 1),
            PDFOutlineItem(title: "Deep Detail", pageIndex: 2, level: 2),
            PDFOutlineItem(title: "Chapter 2", pageIndex: 3, level: 0),
        ]

        let preferredURL = dir.appending(path: "Handbook (Outlined).pdf")
        let firstSaved = try await PDFOutlineEditor.saveWithOutline(
            from: sourceURL,
            items: outlineItems,
            to: preferredURL
        )
        #expect(firstSaved == preferredURL)

        let inspected = try PDFOutlineEditor.inspect(url: firstSaved)
        #expect(inspected.pageCount == 4)
        #expect(inspected.fileName == "Handbook (Outlined).pdf")
        #expect(inspected.items.map(\.title) == outlineItems.map(\.title))
        #expect(inspected.items.map(\.pageIndex) == outlineItems.map(\.pageIndex))
        #expect(inspected.items.map(\.level) == outlineItems.map(\.level))

        // Second write to the same target must never overwrite and must create a -2 copy.
        let secondSaved = try await PDFOutlineEditor.saveWithOutline(
            from: sourceURL,
            items: outlineItems,
            to: preferredURL
        )
        #expect(secondSaved.lastPathComponent == "Handbook (Outlined)-2.pdf")
        #expect(FileManager.default.fileExists(atPath: firstSaved.path))
        #expect(FileManager.default.fileExists(atPath: secondSaved.path))
        #expect(try partialFiles(in: dir).isEmpty)

        // Original PDF remains unchanged with no outline added.
        let originalInspection = try PDFOutlineEditor.inspect(url: sourceURL)
        #expect(originalInspection.items.isEmpty)
    }

    // MARK: Split By Chapters

    @Test func splitByChaptersVerifiesPageCountsHandlesCollisionsAndLeavesNoPartials() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "Book.pdf")
        try makeTextPDF(
            at: sourceURL,
            pages: [
                ["Title Page"],
                ["Chapter 1: Opening"],
                ["Chapter 1 Continued"],
                ["Chapter 2: Finale"],
            ]
        )

        let items = [
            PDFOutlineItem(title: "Opening", pageIndex: 1, level: 0),
            PDFOutlineItem(title: "Opening Detail", pageIndex: 2, level: 1),
            PDFOutlineItem(title: "Finale", pageIndex: 3, level: 0),
        ]

        let outputDir = dir.appending(path: "Chapters", directoryHint: .isDirectory)
        let firstRun = try await PDFOutlineEditor.splitByChapters(
            from: sourceURL,
            items: items,
            includeFrontMatter: true,
            into: outputDir
        )

        #expect(firstRun.chapterCount == 3)
        #expect(firstRun.totalPagesWritten == 4)
        #expect(firstRun.chapterFiles.map(\.lastPathComponent) == [
            "01 - Front Matter.pdf",
            "02 - Opening.pdf",
            "03 - Finale.pdf",
        ])

        let firstPageCounts = try firstRun.chapterFiles.map { url in
            try #require(PDFDocument(url: url)).pageCount
        }
        #expect(firstPageCounts == [1, 2, 1])
        #expect(try partialFiles(in: outputDir).isEmpty)

        // Second split into the same folder appends -2 collision-free suffixes without overwriting.
        let secondRun = try await PDFOutlineEditor.splitByChapters(
            from: sourceURL,
            items: items,
            includeFrontMatter: true,
            into: outputDir
        )

        #expect(secondRun.chapterCount == 3)
        #expect(secondRun.totalPagesWritten == 4)
        #expect(secondRun.chapterFiles.map(\.lastPathComponent) == [
            "01 - Front Matter-2.pdf",
            "02 - Opening-2.pdf",
            "03 - Finale-2.pdf",
        ])
        for file in firstRun.chapterFiles + secondRun.chapterFiles {
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
        #expect(try partialFiles(in: outputDir).isEmpty)
    }

    @Test func splitByChaptersThrowsWhenNoChaptersAvailable() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "Single.pdf")
        try makeTextPDF(at: sourceURL, pages: [["Only Page"]])

        await #expect(throws: PDFOutlineEditorError.noChaptersToSplit) {
            _ = try await PDFOutlineEditor.splitByChapters(
                from: sourceURL,
                items: [],
                includeFrontMatter: false,
                into: dir
            )
        }
    }

    @Test func inspectThrowsUnreadableForMissingFile() {
        let missing = FileManager.default.temporaryDirectory.appending(
            path: "Missing-\(UUID().uuidString).pdf"
        )
        #expect(throws: PDFOutlineEditorError.unreadablePDF) {
            _ = try PDFOutlineEditor.inspect(url: missing)
        }
    }

    // MARK: ViewModel Editing Operations

    @MainActor
    @Test func viewModelEditsTreeLevelsOrderAndPages() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appending(path: "Draft.pdf")
        try makeTextPDF(
            at: sourceURL,
            pages: [["Page 1"], ["Page 2"], ["Page 3"], ["Page 4"]]
        )

        let model = PDFOutlineEditorViewModel(coordinator: PDFWorkCoordinator())
        model.loadPDF(sourceURL)
        for _ in 0..<40 where model.isLoading {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(model.pageCount == 4)
        #expect(model.items.isEmpty)

        model.addItem()
        model.addItem()
        #expect(model.items.count == 2)

        let firstID = model.items[0].id
        let secondID = model.items[1].id

        model.updateTitle(id: firstID, title: "Introduction")
        model.updateTitle(id: secondID, title: "Deep Dive")
        model.updatePage(id: secondID, pageIndex: 2)
        model.indent(id: secondID)
        #expect(model.items[1].level == 1)
        #expect(model.items[1].pageIndex == 2)

        model.outdent(id: secondID)
        #expect(model.items[1].level == 0)

        model.moveUp(id: secondID)
        #expect(model.items[0].id == secondID)

        model.moveDown(id: secondID)
        #expect(model.items[1].id == secondID)

        #expect(model.chapterRanges.count == 2)
        model.delete(id: firstID)
        #expect(model.items.count == 1)

        model.clear()
        #expect(model.sourceURL == nil)
        #expect(model.items.isEmpty)
    }
}
