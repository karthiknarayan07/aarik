import AppCore
import Foundation
import PDFKit
import Testing
@testable import PDFTool

struct PDFInputStagerTests {
    @Test func coordinatesAndStagesInputsWithoutChangingOriginals() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "input.pdf")
        let bytes = Data("original".utf8)
        try bytes.write(to: source)
        let store = PDFTemporaryStore(root: root.appending(path: "work"))
        let output = try store.makeOutput()
        let staged = try PDFInputStager.stage([source], beside: output)
        #expect(staged.count == 1)
        #expect(try Data(contentsOf: staged[0]) == bytes)
        #expect(try Data(contentsOf: source) == bytes)
        store.discard(output)
        #expect(!FileManager.default.fileExists(atPath: staged[0].path))
        #expect(try Data(contentsOf: source) == bytes)
    }
    @Test func refusesToStageWhenVolumeHasInsufficientSpace() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "input.pdf")
        try Data("original".utf8).write(to: source)
        let store = PDFTemporaryStore(root: root.appending(path: "work"))
        let output = try store.makeOutput()
        let disk = DiskSpaceCheck(provider: FakeDiskSpace(available: 10), ledger: SpaceLedger())
        #expect(throws: NotEnoughSpaceError.self) {
            try PDFInputStager.stage([source], beside: output, space: disk, owner: UUID())
        }
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: output.deletingLastPathComponent().path) == [
                ".pdf-tool-owned"
            ])
        store.discard(output)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test func stagedPDFCanBeProcessedAndCleanedUp() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "original.pdf")
        let original = PDFDocument()
        original.insert(PDFPage(), at: 0)
        #expect(original.write(to: source))
        let originalData = try Data(contentsOf: source)
        let session = PDFOutputSession(store: PDFTemporaryStore(root: root.appending(path: "work")))
        let output = try await session.makeOutput()
        let disk = DiskSpaceCheck(provider: FakeDiskSpace(), ledger: SpaceLedger())
        let owner = UUID()
        defer { disk.release(owner: owner) }
        let staged = try PDFInputStager.stage([source], beside: output, space: disk, owner: owner)
        try PDFProcessor.run(inputs: staged, output: output, operation: .protect("secret"))
        let locked = try #require(PDFDocument(url: output))
        #expect(locked.isLocked)
        #expect(locked.unlock(withPassword: "secret"))
        #expect(locked.pageCount == 1)
        await session.discard(output)
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: source) == originalData)
    }

    @Test func failedLaterInputCanBeCleanedWithoutTouchingTheFirst() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "input.pdf")
        let missing = root.appending(path: "missing.pdf")
        let original = Data("original".utf8)
        try original.write(to: source)
        let store = PDFTemporaryStore(root: root.appending(path: "work"))
        let output = try store.makeOutput()
        #expect(throws: (any Error).self) { try PDFInputStager.stage([source, missing], beside: output) }
        store.discard(output)
        #expect(!FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path))
        #expect(try Data(contentsOf: source) == original)
    }

}
