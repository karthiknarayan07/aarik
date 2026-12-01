import Foundation
import Testing

@testable import PDFTool

struct PDFReplacementTests {
    @Test func replacesOnlyAfterCheckingBothFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.pdf")
        let output = directory.appending(path: "verified.pdf")
        let trash = directory.appending(path: "trash.pdf")
        try Data("original".utf8).write(to: original)
        try Data("verified result".utf8).write(to: output)
        let sourceIdentity = try #require(PDFSourceIdentity(url: original))
        let sourceDigest = try PDFReplacement.digest(original)
        let outputDigest = try PDFReplacement.digest(output)
        try PDFReplacement.replace(
            original: original, verifiedOutput: output, sourceIdentity: sourceIdentity, sourceDigest: sourceDigest,
            outputDigest: outputDigest,
            trash: { source in
                try FileManager.default.moveItem(at: source, to: trash); return trash
            })
        #expect(try Data(contentsOf: original) == Data("verified result".utf8))
        #expect(try Data(contentsOf: trash) == Data("original".utf8))
        #expect(try Data(contentsOf: output) == Data("verified result".utf8))
    }

    @Test func changedOriginalOrOutputIsNeverTrashed() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.pdf")
        let output = directory.appending(path: "verified.pdf")
        try Data("original".utf8).write(to: original)
        try Data("verified".utf8).write(to: output)
        let sourceIdentity = try #require(PDFSourceIdentity(url: original))
        let sourceDigest = try PDFReplacement.digest(original)
        let outputDigest = try PDFReplacement.digest(output)
        try Data("changed".utf8).write(to: original)
        #expect(throws: PDFReplacementError.self) {
            try PDFReplacement.replace(
                original: original, verifiedOutput: output, sourceIdentity: sourceIdentity, sourceDigest: sourceDigest,
                outputDigest: outputDigest,
                trash: { _ in
                    Issue.record("Changed originals must not be trashed"); throw CocoaError(.fileWriteUnknown)
                })
        }
        try Data("original".utf8).write(to: original)
        try Data("changed".utf8).write(to: output)
        let restoredIdentity = try #require(PDFSourceIdentity(url: original))
        #expect(throws: PDFReplacementError.self) {
            try PDFReplacement.replace(
                original: original, verifiedOutput: output, sourceIdentity: restoredIdentity,
                sourceDigest: sourceDigest,
                outputDigest: outputDigest,
                trash: { _ in
                    Issue.record("Changed outputs must not be installed"); throw CocoaError(.fileWriteUnknown)
                })
        }
        #expect(try Data(contentsOf: original) == Data("original".utf8))
    }

    @Test func trashFailureKeepsTheOriginalAndVerifiedCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.pdf")
        let output = directory.appending(path: "verified.pdf")
        try Data("original".utf8).write(to: original)
        try Data("verified".utf8).write(to: output)
        let sourceIdentity = try #require(PDFSourceIdentity(url: original))
        let sourceDigest = try PDFReplacement.digest(original)
        let outputDigest = try PDFReplacement.digest(output)
        #expect(throws: (any Error).self) {
            try PDFReplacement.replace(
                original: original, verifiedOutput: output, sourceIdentity: sourceIdentity, sourceDigest: sourceDigest,
                outputDigest: outputDigest,
                trash: { _ in throw CocoaError(.fileWriteNoPermission) })
        }
        #expect(try Data(contentsOf: original) == Data("original".utf8))
        #expect(try Data(contentsOf: output) == Data("verified".utf8))
    }

    @Test func aDifferentFileWithTheSameContentsIsNotTrashed() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.pdf")
        let output = directory.appending(path: "verified.pdf")
        try Data("original".utf8).write(to: original)
        try Data("verified".utf8).write(to: output)
        let identity = try #require(PDFSourceIdentity(url: original))
        let sourceDigest = try PDFReplacement.digest(original)
        let outputDigest = try PDFReplacement.digest(output)
        try FileManager.default.moveItem(at: original, to: directory.appending(path: "old.pdf"))
        try Data("original".utf8).write(to: original)
        #expect(throws: PDFReplacementError.self) {
            try PDFReplacement.replace(
                original: original, verifiedOutput: output, sourceIdentity: identity, sourceDigest: sourceDigest,
                outputDigest: outputDigest,
                trash: { _ in
                    Issue.record("A different file must not be trashed"); throw CocoaError(.fileWriteUnknown)
                })
        }
    }

    @Test func failedInstallRestoresTheOriginalWhenItsNameIsAvailable() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.pdf")
        let output = directory.appending(path: "verified.pdf")
        let trash = directory.appending(path: "trash.pdf")
        try Data("original".utf8).write(to: original)
        try Data("verified".utf8).write(to: output)
        let sourceIdentity = try #require(PDFSourceIdentity(url: original))
        let sourceDigest = try PDFReplacement.digest(original)
        let outputDigest = try PDFReplacement.digest(output)
        #expect(throws: PDFReplacementError.self) {
            try PDFReplacement.replace(
                original: original, verifiedOutput: output, sourceIdentity: sourceIdentity, sourceDigest: sourceDigest,
                outputDigest: outputDigest,
                trash: { source in
                    try FileManager.default.moveItem(at: source, to: trash); return trash
                },
                install: { _, _ in -1 })
        }
        #expect(try Data(contentsOf: original) == Data("original".utf8))
        #expect(try Data(contentsOf: output) == Data("verified".utf8))
    }

    @Test func failedInstallNeverOverwritesAFileThatAppearsAtTheOriginalPath() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.pdf")
        let output = directory.appending(path: "verified.pdf")
        let trash = directory.appending(path: "trash.pdf")
        try Data("original".utf8).write(to: original)
        try Data("verified".utf8).write(to: output)
        let identity = try #require(PDFSourceIdentity(url: original))
        let sourceDigest = try PDFReplacement.digest(original)
        let outputDigest = try PDFReplacement.digest(output)
        #expect(throws: PDFReplacementError.self) {
            try PDFReplacement.replace(
                original: original, verifiedOutput: output, sourceIdentity: identity, sourceDigest: sourceDigest,
                outputDigest: outputDigest,
                trash: { source in
                    try FileManager.default.moveItem(at: source, to: trash); return trash
                },
                install: { _, destination in
                    try? Data("other file".utf8).write(to: destination, options: .withoutOverwriting)
                    return -1
                })
        }
        #expect(try Data(contentsOf: original) == Data("other file".utf8))
        #expect(try Data(contentsOf: trash) == Data("original".utf8))
        #expect(try Data(contentsOf: output) == Data("verified".utf8))
    }
}
