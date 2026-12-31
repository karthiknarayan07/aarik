import Foundation
import PDFKit
import Testing
@testable import PDFTool

private func makePDF(at url: URL, pages: Int = 1, catalogExtra: String = "") throws {
    var objects = ["<< /Type /Catalog /Pages 2 0 R \(catalogExtra) >>"]
    let kids = (0..<pages).map { "\(3 + $0) 0 R" }.joined(separator: " ")
    objects.append("<< /Type /Pages /Count \(pages) /Kids [\(kids)] >>")
    for _ in 0..<pages { objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>") }
    objects.append("<< >>")
    var content = "%PDF-1.4\n"
    var offsets: [Int] = []
    for (index, object) in objects.enumerated() {
        offsets.append(content.utf8.count)
        content += "\(index + 1) 0 obj\n\(object)\nendobj\n"
    }
    let xref = content.utf8.count
    content += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
    for offset in offsets { content += String(format: "%010d 00000 n \n", offset) }
    content += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    try Data(content.utf8).write(to: url)
}

private func temporaryDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

struct PDFOutputNameTests {
    @Test func namesFollowTheInputAndOperation() {
        let input = URL(filePath: "/tmp/Tax Return.pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .protect("x")) == "Tax Return (Locked).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .unlock("x")) == "Tax Return (Unlocked).pdf")
        #expect(
            PDFOutputName.make(inputs: [input], operation: .extract(pages: [1, 2, 3, 4]))
                == "Tax Return (Pages 2–5).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .extract(pages: [2])) == "Tax Return (Page 3).pdf")
        #expect(
            PDFOutputName.make(inputs: [input], operation: .extract(pages: [6, 0, 2, 2]))
                == "Tax Return (Pages 1, 3, 7).pdf")
        #expect(
            PDFOutputName.make(inputs: [input], operation: .extract(pages: [0, 2, 4, 6, 8]))
                == "Tax Return (Selected Pages).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .rotate([0: 90, 1: 180])) == "Tax Return (Rotated).pdf")
        #expect(
            PDFOutputName.make(inputs: [input], operation: .compress(PDFCompressOptions()))
                == "Tax Return (Compressed).pdf")
        #expect(PDFOutputName.make(inputs: [input], operation: .ocr(.accurate)) == "Tax Return (Searchable).pdf")
        #expect(
            PDFOutputName.make(inputs: [input], operation: .organize([PDFPagePlan(sourceIndex: 0)]))
                == "Tax Return (Organized).pdf")
        let second = URL(filePath: "/tmp/b.pdf")
        #expect(PDFOutputName.make(inputs: [input, second], operation: .merge) == "Tax Return (Merged).pdf")
    }

    @Test func stemsAreSanitized() {
        #expect(PDFOutputName.sanitizedStem("a/b:c") == "a-b-c")
        #expect(PDFOutputName.sanitizedStem("..hidden") == "hidden")
        #expect(PDFOutputName.sanitizedStem("  \u{7}\n ") == "Document")
        #expect(PDFOutputName.sanitizedStem("") == "Document")
        let long = PDFOutputName.sanitizedStem(String(repeating: "é", count: 500))
        #expect(long.count == PDFOutputName.maxStemCharacters)
        #expect(
            PDFOutputName.isValid(PDFOutputName.make(inputs: [URL(filePath: "/tmp/\(long).pdf")], operation: .merge)))
    }

    @Test func validNamesAreVisiblePDFsAndOnePathComponent() {
        #expect(PDFOutputName.isValid("Report (Locked).pdf"))
        #expect(!PDFOutputName.isValid(".hidden.pdf"))
        #expect(!PDFOutputName.isValid("a/b.pdf"))
        #expect(!PDFOutputName.isValid("a:b.pdf"))
        #expect(!PDFOutputName.isValid("report.txt"))
        #expect(!PDFOutputName.isValid(".pdf"))
        #expect(!PDFOutputName.isValid(String(repeating: "a", count: 300) + ".pdf"))
    }

    @Test func storeKeepsOnlyDirectoriesWithOneValidOutput() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        #expect(throws: PDFError.write) { try store.makeOutput(named: "../escape.pdf") }
        let output = try store.makeOutput(named: "Report (Locked).pdf")
        #expect(output.lastPathComponent == "Report (Locked).pdf")
        try Data("copy".utf8).write(to: output)
        let second = output.deletingLastPathComponent().appending(path: "Other.pdf")
        try Data("keep".utf8).write(to: second)
        store.discard(output)
        store.sweep()
        #expect(FileManager.default.fileExists(atPath: output.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        try FileManager.default.removeItem(at: second)
        store.discard(output)
        #expect(!FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path))
    }

    @Test func discardRefusesAnUnrelatedPDFName() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PDFTemporaryStore(root: root)
        let output = try store.makeOutput(named: "Mine.pdf")
        store.discard(output.deletingLastPathComponent().appending(path: ".pdf-tool-owned"))
        #expect(FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path))
    }
}

struct PDFFeatureTests {
    @Test func unsupportedErrorNamesWhatWasFound() {
        let message = PDFError.unsupported([.forms, .bookmarks, .scripts]).localizedDescription
        #expect(message.contains("forms, bookmarks and scripts"))
        #expect(PDFError.unsupported([.comments]).localizedDescription.contains("comments or links"))
    }

    @Test func detectsEachFeatureInTheCatalog() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cases: [(String, [PDFFeature])] = [
            ("/Perms << >>", [.signatures]),
            ("/Names << /EmbeddedFiles << >> >>", [.attachments]),
            ("/Names << /JavaScript << >> >>", [.scripts]),
            ("/AcroForm << /Fields [] >> /Perms << >>", [.forms, .signatures]),
            ("", []),
        ]
        for (extra, expected) in cases {
            let url = dir.appending(path: "\(UUID().uuidString).pdf")
            try makePDF(at: url, catalogExtra: extra)
            let document = try #require(PDFDocument(url: url))
            #expect(PDFStructuralSafety.unsupportedFeatures(document) == expected)
        }
    }
}

struct PDFDocumentInspectorTests {
    @Test func readsFactsAndRejectsBadFiles() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = dir.appending(path: "good.pdf")
        try makePDF(at: good, pages: 7)
        let info = try PDFDocumentInspector.inspect(good)
        #expect(info.pageCount == 7)
        #expect(info.byteSize > 0)
        #expect(info.isUsable && !info.isEncrypted)
        let junk = dir.appending(path: "junk.pdf")
        try Data("not a pdf".utf8).write(to: junk)
        #expect(throws: PDFError.invalidInput) { try PDFDocumentInspector.inspect(junk) }
    }

    @Test func lockedFilesAreReportedAndPasswordsAreChecked() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = dir.appending(path: "good.pdf")
        try makePDF(at: good, pages: 2)
        let locked = dir.appending(path: "locked.pdf")
        try PDFProcessor.run(inputs: [good], output: locked, operation: .protect("secret"))
        let info = try PDFDocumentInspector.inspect(locked)
        #expect(info.isLocked && info.isEncrypted && !info.isUsable)
        #expect(try PDFDocumentInspector.accepts(password: "secret", for: locked))
        #expect(try !PDFDocumentInspector.accepts(password: "wrong", for: locked))
    }

    @Test func unsupportedFeaturesAreNamed() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let form = dir.appending(path: "form.pdf")
        try makePDF(at: form, catalogExtra: "/AcroForm << /Fields [] >>")
        let info = try PDFDocumentInspector.inspect(form)
        #expect(info.unsupported == [.forms])
        #expect(!info.isUsable)
    }
}

struct PDFPageSelectionTests {
    @Test func alternatingSelectionUsesVisiblePageNumbers() {
        var selection = PDFPageSelection()
        selection.selectAlternating(count: 5, odd: true)
        #expect(selection.ordered == [0, 2, 4])
        selection.selectAlternating(count: 5, odd: false)
        #expect(selection.ordered == [1, 3])
        selection.selectAlternating(count: 0, odd: true)
        #expect(selection.isEmpty)
        selection.selectAlternating(count: 1, odd: false)
        #expect(selection.isEmpty)
    }

    @Test func invertSelectsOnlyPreviouslyUnselectedPages() {
        var selection = PDFPageSelection()
        selection.toggle(1)
        selection.toggle(3)
        selection.invert(count: 5)
        #expect(selection.ordered == [0, 2, 4])
        selection.invert(count: 5)
        #expect(selection.ordered == [1, 3])
        selection.invert(count: 0)
        #expect(selection.isEmpty)
    }

    @Test func plainClickPicksOnePage() {
        var selection = PDFPageSelection()
        selection.click(2, command: false, shift: false)
        selection.click(5, command: false, shift: false)
        #expect(selection.ordered == [5])
    }

    @Test func commandClickTogglesAndShiftClickExtends() {
        var selection = PDFPageSelection()
        selection.click(1, command: false, shift: false)
        selection.click(4, command: true, shift: false)
        #expect(selection.ordered == [1, 4])
        selection.click(4, command: true, shift: false)
        #expect(selection.ordered == [1])
        selection.click(5, command: false, shift: true)
        #expect(selection.ordered == [4, 5], "extends from the page last clicked")
        selection.click(9, command: true, shift: true)
        #expect(selection.ordered == [4, 5, 6, 7, 8, 9])
    }

    @Test func tapsToggleAndSelectAllSelectsEverything() {
        var selection = PDFPageSelection()
        selection.toggle(3)
        selection.toggle(0)
        selection.toggle(3)
        #expect(selection.ordered == [0])
        selection.selectAll(count: 4)
        #expect(selection.ordered == [0, 1, 2, 3])
        selection.clear()
        #expect(selection.isEmpty)
    }
}

struct PDFThumbnailLayoutTests {
    @Test func aPageKeepsItsShapeInsideItsSquareCell() {
        #expect(PDFThumbnailLayout.fittedSize(aspect: 0.5, side: 100) == CGSize(width: 50, height: 100))
        #expect(PDFThumbnailLayout.fittedSize(aspect: 2, side: 100) == CGSize(width: 100, height: 50))
        #expect(PDFThumbnailLayout.fittedSize(aspect: 0, side: 100) == CGSize(width: 100, height: 100))
    }
}

@MainActor
struct PDFToolModelTests {
    private func makeWorkspace(root: URL, acknowledged: Bool = true) -> (PDFWorkspace, UserDefaults) {
        let defaults = UserDefaults(suiteName: "PDFToolTests-\(UUID().uuidString)")!
        let consent = PDFConsent(defaults: defaults)
        if acknowledged { consent.acknowledge() }
        let workspace = PDFWorkspace(
            coordinator: PDFWorkCoordinator(), session: PDFOutputSession(store: PDFTemporaryStore(root: root)),
            consent: consent)
        return (workspace, defaults)
    }

    private func settle(_ model: PDFToolModel) async {
        for _ in 0..<400 where model.isWorking || model.isReading { try? await Task.sleep(for: .milliseconds(25)) }
    }

    @Test func extractingEvenPagesLeavesTheOriginalUnchanged() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source, pages: 5)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .extract)
        model.add([source])
        await settle(model)
        model.selectAlternating(odd: false)
        #expect(model.selection.ordered == [1, 3])
        model.start()
        await settle(model)
        let result = try #require(model.result)
        #expect(result.url.lastPathComponent == "Report (Pages 2, 4).pdf")
        #expect(PDFDocument(url: result.url)?.pageCount == 2)
        #expect(PDFDocument(url: source)?.pageCount == 5)
        await workspace.cancelAllAndWait()
    }

    @Test func extractingScatteredPagesKeepsThemInDocumentOrder() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source, pages: 6)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .extract)
        model.add([source])
        await settle(model)
        #expect(model.pageCount == 6)
        #expect(!model.canStart)
        model.click(4, command: false, shift: false)
        model.click(0, command: true, shift: false)
        model.click(2, command: true, shift: false)
        #expect(model.primaryTitle == "Extract 3 Pages")
        #expect(model.canStart)
        model.start()
        await settle(model)
        let result = try #require(model.result)
        #expect(result.url.lastPathComponent == "Report (Pages 1, 3, 5).pdf")
        #expect(result.pageCount == 3)
        #expect(PDFDocument(url: result.url)?.pageCount == 3)
        #expect(PDFDocument(url: source)?.pageCount == 6)
        model.startOver()
        for _ in 0..<100 where FileManager.default.fileExists(atPath: result.url.path) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(!FileManager.default.fileExists(atPath: result.url.path))
        #expect(model.documents.isEmpty && model.selection.isEmpty)
    }

    @Test func resettingSelectedRotationsPreservesOtherChanges() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Scan.pdf")
        try makePDF(at: source, pages: 3)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .rotate)
        model.add([source])
        await settle(model)
        model.selectAll()
        #expect(!model.canResetSelectedRotations)
        model.turn(90)
        #expect(model.canResetSelectedRotations)
        model.click(1, command: false, shift: false)
        model.resetSelectedRotations()
        #expect(model.turns == [0: 90, 2: 90])
        #expect(!model.canResetSelectedRotations)
        model.start()
        await settle(model)
        let result = try #require(model.result)
        let output = try #require(PDFDocument(url: result.url))
        #expect((0..<3).map { output.page(at: $0)?.rotation } == [90, 0, 90])
        #expect((0..<3).map { PDFDocument(url: source)?.page(at: $0)?.rotation } == [0, 0, 0])
        await workspace.cancelAllAndWait()
    }

    @Test func rotatingTurnsOnlyThePagesThatChanged() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Scan.pdf")
        try makePDF(at: source, pages: 4)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .rotate)
        model.add([source])
        await settle(model)
        model.click(1, command: false, shift: false)
        model.click(3, command: true, shift: false)
        model.turn(90)
        model.turn(90)
        model.turn(90)
        #expect(model.turns == [1: 270, 3: 270])
        model.turn(90)
        #expect(model.turns.isEmpty)
        #expect(!model.canStart)
        model.turn(90)
        model.click(3, command: false, shift: false)
        model.turn(180)
        model.click(1, command: false, shift: false)
        #expect(model.turns == [1: 90, 3: 270])
        #expect(model.pageDescription(1) == "Page 2, selected, rotated 90° clockwise")
        #expect(model.pageDescription(3) == "Page 4, rotated 90° counterclockwise")
        #expect(model.primaryTitle == "Rotate 2 Pages")
        model.start()
        await settle(model)
        let result = try #require(model.result)
        let rotated = try #require(PDFDocument(url: result.url))
        #expect(rotated.pageCount == 4)
        #expect((0..<4).map { rotated.page(at: $0)?.rotation } == [0, 90, 0, 270])
        await workspace.cancelAllAndWait()
    }

    @Test func unreadableFileShowsTheErrorInsteadOfADocument() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let junk = dir.appending(path: "junk.pdf")
        try Data("nope".utf8).write(to: junk)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .rotate)
        model.add([junk])
        await settle(model)
        #expect(model.documents.isEmpty)
        #expect(model.error == PDFError.invalidInput.localizedDescription)
        #expect(model.notice?.kind == .failure)
    }

    @Test func lockedAndUnsupportedFilesAreRefusedWithAReason() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appending(path: "plain.pdf")
        try makePDF(at: plain, pages: 2)
        let locked = dir.appending(path: "locked.pdf")
        try PDFProcessor.run(inputs: [plain], output: locked, operation: .protect("secret"))
        let form = dir.appending(path: "form.pdf")
        try makePDF(at: form, catalogExtra: "/AcroForm << /Fields [] >>")
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let extract = workspace.model(for: .extract)
        extract.add([locked])
        await settle(extract)
        #expect(extract.notice?.text.contains("locked") == true)
        #expect(!extract.canStart)
        let lock = workspace.model(for: .lock)
        lock.add([form])
        await settle(lock)
        #expect(lock.notice?.text.contains("forms") == true)
        lock.password = "secret"
        lock.confirmation = "secret"
        #expect(!lock.canStart)
        let unlock = workspace.model(for: .unlock)
        unlock.add([plain])
        await settle(unlock)
        #expect(unlock.notice?.text.contains("no password") == true)
    }

    @Test func unlockReportsWhetherThePasswordWorks() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appending(path: "plain.pdf")
        try makePDF(at: plain, pages: 2)
        let locked = dir.appending(path: "Secret.pdf")
        try PDFProcessor.run(inputs: [plain], output: locked, operation: .protect("secret"))
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .unlock)
        model.add([locked])
        await settle(model)
        #expect(!model.canStart)
        model.password = "wrong"
        for _ in 0..<100 where model.passwordCheck != .rejected { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.passwordCheck == .rejected)
        model.password = "secret"
        for _ in 0..<100 where model.passwordCheck != .accepted { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.passwordCheck == .accepted)
        model.start()
        await settle(model)
        #expect(model.result?.url.lastPathComponent == "Secret (Unlocked).pdf")
        #expect(model.password.isEmpty)
        await workspace.cancelAllAndWait()
    }

    @Test func aWrongPasswordFailsWithAPlainSentenceAndKeepsNothing() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appending(path: "plain.pdf")
        try makePDF(at: plain)
        let locked = dir.appending(path: "Secret.pdf")
        try PDFProcessor.run(inputs: [plain], output: locked, operation: .protect("secret"))
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .unlock)
        model.add([locked])
        await settle(model)
        model.password = "wrong"
        model.start()
        await settle(model)
        #expect(model.result == nil)
        #expect(model.error == "That password didn’t unlock this PDF.")
        #expect(model.password.isEmpty)
    }

    @Test func passwordsAreClearedAfterARunAndQuitRemovesTheFinishedCopy() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source, pages: 3)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .lock)
        model.add([source])
        await settle(model)
        model.password = "secret"
        model.confirmation = "secret"
        model.start()
        await settle(model)
        #expect(model.password.isEmpty && model.confirmation.isEmpty)
        let result = try #require(model.result)
        #expect(result.url.lastPathComponent == "Report (Locked).pdf")
        #expect(result.pageCount == 3)
        await workspace.cancelAllAndWait()
        #expect(model.result == nil)
        #expect(!FileManager.default.fileExists(atPath: result.url.path))
    }

    @Test func mismatchedOrInvalidPasswordsCannotStart() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .lock)
        model.add([source])
        await settle(model)
        model.password = "secret"
        model.confirmation = "secre"
        #expect(!model.canStart && !model.passwordsMatch)
        model.confirmation = "secret"
        #expect(model.canStart && model.passwordsMatch)
        model.password = "café"
        model.confirmation = "café"
        #expect(!model.canStart && !model.passwordIsAllowed)
    }

    @Test func mergeKeepsTheOrderTheListIsGivenAndNeedsTwoFiles() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let one = dir.appending(path: "One.pdf")
        let two = dir.appending(path: "Two.pdf")
        try makePDF(at: one, pages: 1)
        try makePDF(at: two, pages: 3)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .merge)
        model.add([one])
        await settle(model)
        #expect(!model.canStart)
        model.add([two, dir.appending(path: "notes.txt")])
        await settle(model)
        #expect(model.documents.map(\.name) == ["One.pdf", "Two.pdf"])
        model.move(from: IndexSet(integer: 1), to: 0)
        #expect(model.documents.map(\.name) == ["Two.pdf", "One.pdf"])
        #expect(model.primaryTitle == "Merge 2 PDFs")
        model.start()
        await settle(model)
        let result = try #require(model.result)
        #expect(result.url.lastPathComponent == "Two (Merged).pdf")
        #expect(result.pageCount == 4)
        model.remove(at: IndexSet(integer: 0))
        #expect(model.documents.count == 2, "a finished screen keeps its files until Start Over")
        await workspace.cancelAllAndWait()
    }

    @Test func theFirstCopyAsksForConsentAndRemembersTheAnswer() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source)
        let (workspace, defaults) = makeWorkspace(root: dir.appending(path: "work"), acknowledged: false)
        let model = workspace.model(for: .lock)
        model.add([source])
        await settle(model)
        model.password = "secret"
        model.confirmation = "secret"
        model.start()
        #expect(model.isShowingConsent && model.startsAfterConsent)
        #expect(!model.isWorking && model.result == nil)
        model.consentCancel()
        #expect(!model.isShowingConsent && !workspace.consent.isAcknowledged)
        #expect(!defaults.bool(forKey: PDFConsent.key))
        model.start()
        model.consentContinue()
        #expect(workspace.consent.isAcknowledged)
        #expect(defaults.bool(forKey: PDFConsent.key))
        #expect(PDFConsent(defaults: defaults).isAcknowledged)
        await settle(model)
        #expect(model.result != nil)
        // Another action no longer asks, and the note's sheet doesn't start anything.
        let other = workspace.model(for: .extract)
        other.showAbout()
        #expect(other.isShowingConsent && !other.startsAfterConsent)
        other.consentContinue()
        #expect(other.documents.isEmpty && !other.isWorking)
        await workspace.cancelAllAndWait()
    }

    @Test func eachActionKeepsItsOwnFilesWhileAnotherIsUsed() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Report.pdf")
        try makePDF(at: source, pages: 2)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        workspace.model(for: .extract).add([source])
        workspace.model(for: .rotate).add([source])
        await settle(workspace.model(for: .extract))
        await settle(workspace.model(for: .rotate))
        workspace.model(for: .extract).selectAll()
        #expect(workspace.model(for: .extract).selection.count == 2)
        #expect(workspace.model(for: .rotate).selection.isEmpty)
        #expect(workspace.model(for: .lock).documents.isEmpty)
    }

    @Test func organizingPagesReordersRotatesRemovesAndSavesCleanly() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "Deck.pdf")
        try makePDF(at: source, pages: 3)
        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))
        let model = workspace.model(for: .organize)
        model.add([source])
        await settle(model)

        #expect(model.organizedSlots.count == 3)
        #expect(!model.canStart, "no changes made yet")

        model.reverseOrganizedOrder()
        #expect(model.organizedSlots.map(\.sourceIndex) == [2, 1, 0])
        #expect(model.canStart)

        let middleID = model.organizedSlots[1].id
        model.toggleRemoveOrganized(middleID)
        #expect(model.keptOrganizedCount == 2)

        let firstID = model.organizedSlots[0].id
        model.toggleOrganizedSelection(firstID)
        model.rotateSelectedOrganized(90)
        #expect(model.turnedOrganizedCount == 1)

        model.start()
        await settle(model)
        let result = try #require(model.result)
        #expect(result.pageCount == 2)
        let saved = try #require(PDFDocument(url: result.url))
        #expect(saved.pageCount == 2)
        #expect(saved.page(at: 0)?.rotation == 90)
        await workspace.cancelAllAndWait()
    }

    @Test func modelRecordsOriginalByteSizeOnCompressAndTextOnOCR() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let scan = dir.appending(path: "Scan.pdf")

        // Build a raster PDF large enough to compress (noisy photo-like region + crisp header text for OCR).
        let width = 1600
        let height = 2000
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<1400 {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                pixels[offset] = UInt8((x * 7 + y * 13) % 256)
                pixels[offset + 1] = UInt8((x * 3 + y * 19) % 256)
                pixels[offset + 2] = UInt8((x * 11 + y * 5) % 256)
                pixels[offset + 3] = 255
            }
        }
        let bitmap = try pixels.withUnsafeMutableBytes { bytes -> CGContext in
            try #require(
                CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 96, nil)
        let attributed = NSAttributedString(
            string: "RECEIPT 9876",
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                    red: 0, green: 0, blue: 0, alpha: 1),
            ])
        bitmap.textPosition = CGPoint(x: 100, y: 1650)
        CTLineDraw(CTLineCreateWithAttributedString(attributed), bitmap)
        let cgImage = try #require(bitmap.makeImage())

        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let writer = try #require(CGContext(scan as CFURL, mediaBox: &box, nil))
        writer.beginPDFPage(nil)
        writer.draw(cgImage, in: box)
        writer.endPDFPage()
        writer.closePDF()

        let (workspace, _) = makeWorkspace(root: dir.appending(path: "work"))

        let compress = workspace.model(for: .compress)
        compress.add([scan])
        await settle(compress)
        compress.compressionPreset = .smaller
        compress.start()
        await settle(compress)
        let compressedResult = try #require(compress.result)
        let originalBytes = try #require(compressedResult.originalByteSize)
        #expect(compressedResult.byteSize < originalBytes)

        let ocr = workspace.model(for: .ocr)
        ocr.add([scan])
        await settle(ocr)
        ocr.start()
        await settle(ocr)
        let ocrResult = try #require(ocr.result)
        let text = try #require(ocrResult.extractedText)
        #expect(text.localizedCaseInsensitiveContains("RECEIPT"))

        await workspace.cancelAllAndWait()
    }
}

struct PDFBatchFileExporterTests {
    @Test func copyFilesIsAtomicCollisionFreeAndHandlesExtensionlessNames() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appending(path: "src", directoryHint: .isDirectory)
        let destDir = root.appending(path: "dest", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let pdfSource = srcDir.appending(path: "report.pdf")
        let bareSource = srcDir.appending(path: "manifest")
        try Data("new-pdf".utf8).write(to: pdfSource)
        try Data("new-manifest".utf8).write(to: bareSource)

        let existingPDF = destDir.appending(path: "report.pdf")
        let existingBare = destDir.appending(path: "manifest")
        try Data("keep-original-pdf".utf8).write(to: existingPDF)
        try Data("keep-original-manifest".utf8).write(to: existingBare)

        let saved = try await PDFBatchFileExporter.copyFiles([pdfSource, bareSource], to: destDir)
        #expect(saved.count == 2)
        #expect(saved[0].lastPathComponent == "report-2.pdf")
        #expect(saved[1].lastPathComponent == "manifest-2")
        #expect(try String(contentsOf: existingPDF, encoding: .utf8) == "keep-original-pdf")
        #expect(try String(contentsOf: existingBare, encoding: .utf8) == "keep-original-manifest")
        #expect(try String(contentsOf: saved[0], encoding: .utf8) == "new-pdf")
        #expect(try String(contentsOf: saved[1], encoding: .utf8) == "new-manifest")

        let children = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
        #expect(!children.contains { $0.contains(".partial-") })
    }

    @Test func copyFilesRespectsCancellation() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let src = root.appending(path: "input.pdf")
        let destDir = root.appending(path: "dest", directoryHint: .isDirectory)
        try Data("pdf-data".utf8).write(to: src)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let task = Task {
            try await PDFBatchFileExporter.copyFiles([src], to: destDir)
        }
        task.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        let children = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
        #expect(!children.contains { $0.contains(".partial-") })
    }
}
