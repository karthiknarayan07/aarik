import AppCore
import CoreGraphics
import CoreText
import Foundation
import Testing
import os
@testable import PDFTool

struct PDFComparatorTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "PDFComparatorTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makePDF(at url: URL, pages: [[String]]) throws {
        var box = CGRect(x: 0, y: 0, width: 400, height: 600)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)

        for lines in pages {
            var media = box
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)
            ]
            context.beginPDFPage(pageInfo as CFDictionary)
            var y: CGFloat = 540
            for line in lines {
                let attributed = NSAttributedString(
                    string: line,
                    attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
                )
                context.textPosition = CGPoint(x: 32, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
                y -= 28
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    // MARK: Pure Diff Engine

    @Test func diffLinesHandlesIdenticalTextAndNormalizesLineEndings() {
        let left = "Alpha\r\nBeta\rGamma\n"
        let right = "Alpha\nBeta\nGamma"
        let diff = PDFComparator.diffLines(left: left, right: right)
        #expect(diff.count == 3)
        #expect(diff.map(\.kind) == [.unchanged, .unchanged, .unchanged])
        #expect(diff.map(\.text) == ["Alpha", "Beta", "Gamma"])
        #expect(diff.map(\.id) == [0, 1, 2])
    }

    @Test func diffLinesHandlesAdditionsDeletionsReplacementsAndEmptyStrings() {
        // Pure additions
        let added = PDFComparator.diffLines(left: "One\nThree", right: "One\nTwo\nThree\nFour")
        #expect(added.map(\.kind) == [.unchanged, .added, .unchanged, .added])
        #expect(added.map(\.text) == ["One", "Two", "Three", "Four"])

        // Pure deletions
        let deleted = PDFComparator.diffLines(left: "One\nTwo\nThree", right: "One\nThree")
        #expect(deleted.map(\.kind) == [.unchanged, .removed, .unchanged])
        #expect(deleted.map(\.text) == ["One", "Two", "Three"])

        // Replacement (removed precedes added in unified order)
        let replaced = PDFComparator.diffLines(
            left: "Header\nOld Price: 100\nFooter",
            right: "Header\nNew Price: 120\nFooter"
        )
        #expect(replaced.map(\.kind) == [.unchanged, .removed, .added, .unchanged])
        #expect(replaced.map(\.text) == ["Header", "Old Price: 100", "New Price: 120", "Footer"])

        // Empty cases
        #expect(PDFComparator.diffLines(left: "", right: "").isEmpty)

        let fromEmpty = PDFComparator.diffLines(left: "", right: "First\nSecond")
        #expect(fromEmpty.map(\.kind) == [.added, .added])
        #expect(fromEmpty.map(\.text) == ["First", "Second"])

        let toEmpty = PDFComparator.diffLines(left: "Only", right: "")
        #expect(toEmpty.map(\.kind) == [.removed])
        #expect(toEmpty.map(\.text) == ["Only"])
    }

    // MARK: Real PDF Comparison

    @Test func compareIdenticalPDFsReportsZeroChangesAndCleanMarkdown() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let v1 = dir.appending(path: "Policy-v1.pdf")
        let v2 = dir.appending(path: "Policy-v2.pdf")
        let content = [
            ["ANNUAL POLICY", "Section 1: Scope"],
            ["Section 2: Privacy", "All processing runs offline."],
        ]
        try makePDF(at: v1, pages: content)
        try makePDF(at: v2, pages: content)

        let progressUpdates = OSAllocatedUnfairLock(initialState: [(Int, Int)]())
        let report = try PDFComparator.compare(left: v1, right: v2) { completed, total in
            progressUpdates.withLock { $0.append((completed, total)) }
        }

        #expect(report.leftURL == v1)
        #expect(report.rightURL == v2)
        #expect(report.leftPageCount == 2)
        #expect(report.rightPageCount == 2)
        #expect(report.pages.count == 2)
        #expect(report.changedPageCount == 0)
        #expect(report.totalAddedLines == 0)
        #expect(report.totalRemovedLines == 0)
        #expect(report.pages.allSatisfy { !$0.isChanged && $0.leftExists && $0.rightExists })

        let updates = progressUpdates.withLock { $0 }
        #expect(updates.first?.0 == 0)
        #expect(updates.last?.0 == 2)
        #expect(updates.last?.1 == 2)

        let markdown = report.markdownSummary()
        #expect(markdown.contains("Policy-v1.pdf"))
        #expect(markdown.contains("Policy-v2.pdf"))
        #expect(markdown.contains("No text or page differences were found."))
    }

    @Test func compareModifiedTextPageDetectsChangedPageAndFormatsMarkdownDiff() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let v1 = dir.appending(path: "Contract-v1.pdf")
        let v2 = dir.appending(path: "Contract-v2.pdf")
        try makePDF(
            at: v1,
            pages: [
                ["MASTER AGREEMENT", "Effective Date: January 1"],
                ["Payment Term: Net 30", "Currency: USD"],
            ])
        try makePDF(
            at: v2,
            pages: [
                ["MASTER AGREEMENT", "Effective Date: January 1"],
                ["Payment Term: Net 45", "Currency: USD"],
            ])

        let report = try PDFComparator.compare(left: v1, right: v2)

        #expect(report.leftPageCount == 2)
        #expect(report.rightPageCount == 2)
        #expect(report.changedPageCount == 1)
        #expect(report.totalAddedLines >= 1)
        #expect(report.totalRemovedLines >= 1)

        let page1 = try #require(report.pages.first)
        #expect(page1.pageNumber == 1)
        #expect(!page1.isChanged)

        let page2 = try #require(report.pages.dropFirst().first)
        #expect(page2.pageNumber == 2)
        #expect(page2.isChanged)
        #expect(page2.lines.contains { $0.kind == .removed && $0.text.contains("Net 30") })
        #expect(page2.lines.contains { $0.kind == .added && $0.text.contains("Net 45") })

        let markdown = report.markdownSummary()
        #expect(markdown.contains("# PDF Comparison Report"))
        #expect(markdown.contains("## Page 2"))
        #expect(!markdown.contains("## Page 1"))
        #expect(markdown.contains("- ") && markdown.contains("Net 30"))
        #expect(markdown.contains("+ ") && markdown.contains("Net 45"))
    }

    @Test func compareAddedTrailingPageMarksPresenceAndSummarizesAddition() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let v1 = dir.appending(path: "Draft-v1.pdf")
        let v2 = dir.appending(path: "Draft-v2.pdf")
        try makePDF(
            at: v1,
            pages: [
                ["Chapter One"],
                ["Chapter Two"],
            ])
        try makePDF(
            at: v2,
            pages: [
                ["Chapter One"],
                ["Chapter Two"],
                ["Appendix A: Changelog"],
            ])

        let report = try PDFComparator.compare(left: v1, right: v2)

        #expect(report.leftPageCount == 2)
        #expect(report.rightPageCount == 3)
        #expect(report.pages.count == 3)
        #expect(report.changedPageCount == 1)
        #expect(report.totalRemovedLines == 0)
        #expect(report.totalAddedLines >= 1)

        let addedPage = try #require(report.pages.last)
        #expect(addedPage.id == 2)
        #expect(addedPage.pageNumber == 3)
        #expect(!addedPage.leftExists)
        #expect(addedPage.rightExists)
        #expect(addedPage.isChanged)
        #expect(addedPage.lines.contains { $0.kind == .added && $0.text.contains("Appendix A") })

        let markdown = report.markdownSummary()
        #expect(markdown.contains("## Page 3 (Added Page)"))
        #expect(markdown.contains("+ ") && markdown.contains("Appendix A"))
    }

    @Test func compareRejectsUnreadableAndLockedPDFs() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let valid = dir.appending(path: "Valid.pdf")
        try makePDF(at: valid, pages: [["Hello"]])

        let corrupt = dir.appending(path: "Corrupt.pdf")
        try Data("not a pdf".utf8).write(to: corrupt)
        #expect(throws: PDFComparatorError.unreadablePDF("Corrupt.pdf")) {
            _ = try PDFComparator.compare(left: valid, right: corrupt)
        }

        let missing = dir.appending(path: "Missing.pdf")
        #expect(throws: PDFComparatorError.unreadablePDF("Missing.pdf")) {
            _ = try PDFComparator.compare(left: missing, right: valid)
        }

        let locked = dir.appending(path: "Locked.pdf")
        try PDFProcessor.run(inputs: [valid], output: locked, operation: .protect("secret"))
        #expect(throws: PDFComparatorError.lockedPDF("Locked.pdf")) {
            _ = try PDFComparator.compare(left: valid, right: locked)
        }
    }

    // MARK: ViewModel & Workspace Integration

    @MainActor
    @Test func workspaceReceiveSwapAndCompareReleaseRelaunchGate() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let v1 = dir.appending(path: "Spec-v1.pdf")
        let v2 = dir.appending(path: "Spec-v2.pdf")
        try makePDF(at: v1, pages: [["Intro"], ["Budget: 1000"]])
        try makePDF(at: v2, pages: [["Intro"], ["Budget: 1500"]])

        let gate = RelaunchGate()
        let coordinator = PDFWorkCoordinator(relaunchGate: gate)
        let defaults = try #require(UserDefaults(suiteName: "PDFComparatorTests-\(UUID().uuidString)"))
        let workspace = PDFWorkspace(
            coordinator: coordinator,
            session: PDFOutputSession(store: PDFTemporaryStore(root: dir.appending(path: "work"))),
            consent: PDFConsent(defaults: defaults)
        )

        workspace.receive(PDFServiceRequest(action: .compare, urls: [v1, v2]))
        let model = workspace.compareModel
        #expect(model.leftURL == v1)
        #expect(model.rightURL == v2)
        #expect(model.canCompare)

        model.swapDocuments()
        #expect(model.leftURL == v2)
        #expect(model.rightURL == v1)

        model.swapDocuments()
        model.compare()
        for _ in 0..<200 where model.isComparing {
            try? await Task.sleep(for: .milliseconds(20))
        }

        let report = try #require(model.report)
        #expect(report.changedPageCount == 1)
        #expect(model.errorMessage == nil)
        #expect(!gate.hasIndependentWork)

        #expect(model.displayedPages.count == 2)
        model.onlyChangedPages = true
        #expect(model.displayedPages.count == 1)
        #expect(model.displayedPages.first?.pageNumber == 2)

        await workspace.cancelAllAndWait()
    }
}
