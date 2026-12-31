import AVFoundation
import Assistant
import CoreGraphics
import Foundation
import ImageIO
import MediaTestSupport
import PDFKit
import Testing
import UniformTypeIdentifiers

@testable import MetadataTool

private func makeTempDir() throws -> URL {
    let dir = URL.temporaryDirectory.appending(path: "metadata-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeImageFixture(at url: URL, exifDate: String? = nil, includeSecrets: Bool) throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 140, count: 64 * 48 * 4)
    let ctx = try #require(
        CGContext(
            data: &pixels, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 64 * 4,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let cgImage = try #require(ctx.makeImage())
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))

    var props: [CFString: Any] = [:]
    var exif: [CFString: Any] = [:]
    if let exifDate {
        exif[kCGImagePropertyExifDateTimeOriginal] = exifDate
    }
    if includeSecrets {
        props[kCGImagePropertyGPSDictionary] = [
            kCGImagePropertyGPSLatitude: 37.3349,
            kCGImagePropertyGPSLongitude: -122.0090,
        ]
        exif[kCGImagePropertyExifUserComment] = "PrivateNote"
        exif[kCGImagePropertyExifBodySerialNumber] = "SN99999"
        props[kCGImagePropertyTIFFDictionary] = [
            kCGImagePropertyTIFFMake: "AcmeCam",
            kCGImagePropertyTIFFModel: "ModelX",
            kCGImagePropertyTIFFArtist: "Jane Doe",
        ]
    }
    if !exif.isEmpty { props[kCGImagePropertyExifDictionary] = exif }
    CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
    #expect(CGImageDestinationFinalize(dest))
}

private func makePDFFixture(at url: URL) throws {
    let page = PDFPage()
    let doc = PDFDocument()
    doc.insert(page, at: 0)
    doc.documentAttributes = [
        PDFDocumentAttribute.authorAttribute: "Alice Secret",
        PDFDocumentAttribute.creatorAttribute: "TopSecretApp",
        PDFDocumentAttribute.subjectAttribute: "Confidential Brief",
        PDFDocumentAttribute.keywordsAttribute: ["private", "internal"],
    ]
    #expect(doc.write(to: url))
}

@Suite struct MetadataToolTests {
    @Test func catalogIncludesAllActionsWithDistinctIDs() {
        let tool = MetadataTool()
        #expect(tool.id == "metadata")
        #expect(MetadataAction.allCases.count == 5)
        #expect(Set(MetadataAction.allCases.map(\.id)).count == 5)
        #expect(MetadataAction.allCases.contains(.specMatrix))
        #expect(tool.accepts(.file(URL(filePath: "/tmp/a.jpg"))))
        #expect(tool.accepts(.file(URL(filePath: "/tmp/a.pdf"))))
        #expect(tool.accepts(.file(URL(filePath: "/tmp/a.mov"))))
        #expect(!tool.accepts(.file(URL(filePath: "/tmp/a.txt"))))
    }

    @Test func scrubImageStripsGPSSerialsAndArtistWhilePreservingSource() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "vacation.jpg")
        try makeImageFixture(at: source, exifDate: "2026:05:14 10:30:00", includeSecrets: true)
        let outDir = dir.appending(path: "out", directoryHint: .isDirectory)

        let result = try await MetadataScrubber.scrub(sourceURL: source, destinationDirectory: outDir)
        #expect(FileManager.default.fileExists(atPath: result.outputURL.path))
        #expect(result.outputURL != source)
        #expect(result.removedItems.contains { $0.category == .location } || !result.removedItems.isEmpty)

        // Post-scrub inspection confirms no sensitive keys remain.
        let verified = try await MetadataInspectorService.inventory(of: result.outputURL)
        #expect(verified["exif.UserComment"] == nil)
        #expect(verified["exif.BodySerialNumber"] == nil)
        #expect(verified["tiff.Artist"] == nil)
        #expect(verified.items.allSatisfy { $0.category != .location })

        // Source still retains original metadata untouched.
        let originalCheck = try await MetadataInspectorService.inventory(of: source)
        #expect(originalCheck["exif.BodySerialNumber"]?.value == "SN99999")
    }

    @Test func scrubPDFRemovesAuthorCreatorSubjectAndKeywords() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "report.pdf")
        try makePDFFixture(at: source)
        let outDir = dir.appending(path: "out", directoryHint: .isDirectory)

        let result = try await MetadataScrubber.scrub(sourceURL: source, destinationDirectory: outDir)
        let after = try await MetadataInspectorService.inventory(of: result.outputURL)
        #expect(after["pdf.author"] == nil)
        #expect(after["pdf.creator"] == nil)
        #expect(after["pdf.subject"] == nil)
        #expect(after["pdf.keywords"] == nil)
        #expect(after["pdf.pageCount"]?.value == "1")

        // Verify comparison between dirty source and scrubbed copy surfaces the stripped tags.
        let comparison = try await MetadataInspectorService.compare(first: source, second: result.outputURL)
        #expect(comparison.diff.lost.contains { $0.key == "pdf.author" })
    }

    @Test func scrubVideoStripsLocationMakeAndModelViaPassthrough() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var options = ClipOptions()
        options.width = 320
        options.height = 180
        options.fps = 10
        options.seconds = 0.4
        options.hdr = .sdr
        options.includeAudio = false
        options.quickTimeMetadata = [
            "com.apple.quicktime.location.ISO6709": "+37.3349-122.0090+010.0/",
            "com.apple.quicktime.make": "Apple",
            "com.apple.quicktime.model": "iPhone Test",
        ]
        let source = try await FixtureFactory.makeClip(options)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }

        let outDir = dir.appending(path: "video-out", directoryHint: .isDirectory)
        let result = try await MetadataScrubber.scrub(sourceURL: source, destinationDirectory: outDir)

        let after = try await MetadataInspectorService.inventory(of: result.outputURL)
        #expect(after.items.allSatisfy { $0.category != .location })
        #expect(after["qt.com.apple.quicktime.make"] == nil)
        #expect(after["qt.com.apple.quicktime.model"] == nil)
    }

    @Test func captureDateFixerDetectsShiftsAndRevertsCleanly() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo = dir.appending(path: "trip.jpg")
        try makeImageFixture(at: photo, exifDate: "2026:07:10 12:00:00", includeSecrets: false)

        let initialCreated = (try photo.resourceValues(forKeys: [.creationDateKey]).creationDate)!

        let previews = await CaptureDateFixer.preview(urls: [photo], mode: .shift(seconds: 3600))
        #expect(previews.count == 1)
        #expect(previews[0].origin == .embeddedEXIF)
        #expect(
            abs(previews[0].proposedDate.timeIntervalSince(previews[0].detectedCaptureDate) - 3600) < 1)

        let receipt = try CaptureDateFixer.apply(previews: previews)
        let updatedAttrs = try FileManager.default.attributesOfItem(atPath: photo.path)
        let updatedCreated = updatedAttrs[.creationDate] as? Date
        #expect(updatedCreated != nil)
        #expect(abs((updatedCreated?.timeIntervalSince(previews[0].proposedDate)) ?? 99) < 2)

        try CaptureDateFixer.undo(receipt)
        let revertedAttrs = try FileManager.default.attributesOfItem(atPath: photo.path)
        let revertedCreated = revertedAttrs[.creationDate] as? Date
        #expect(abs((revertedCreated?.timeIntervalSince(initialCreated)) ?? 99) < 2)
    }

    @Test func batchRenamerPlansCollisionFreeAndSwapsWithUndo() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = dir.appending(path: "alpha.jpg")
        let second = dir.appending(path: "beta.jpg")
        let blocker = dir.appending(path: "2026-07-10_alpha.jpg")
        try makeImageFixture(at: first, exifDate: "2026:07:10 08:00:00", includeSecrets: false)
        try makeImageFixture(at: second, exifDate: "2026:07:10 09:00:00", includeSecrets: false)
        try Data("occupied".utf8).write(to: blocker)

        let plan = await BatchRenamer.plan(urls: [first, second], template: "{Date}_{CleanName}")
        #expect(plan.count == 2)
        // `2026-07-10_alpha.jpg` already exists on disk, so the first item gets a `-2` suffix instead of colliding.
        #expect(plan[0].proposedName == "2026-07-10_alpha-2.jpg")
        #expect(plan[0].status == .collisionResolved)
        #expect(plan[1].proposedName == "2026-07-10_beta.jpg")

        let receipt = try BatchRenamer.execute(plan: plan)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: plan[0].proposedURL.path))
        #expect(FileManager.default.fileExists(atPath: blocker.path))

        // Undo restores exact original filenames without touching `blocker`.
        try BatchRenamer.undo(receipt)
        #expect(FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(!FileManager.default.fileExists(atPath: plan[0].proposedURL.path))
    }

    @Test func batchRenamerHandlesIntraBatchSwapWithoutDataLoss() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appending(path: "a.txt")
        let b = dir.appending(path: "b.txt")
        try Data("contents-of-a".utf8).write(to: a)
        try Data("contents-of-b".utf8).write(to: b)

        let swapPlan = [
            RenamePlanItem(originalURL: a, proposedURL: b, status: .ready),
            RenamePlanItem(originalURL: b, proposedURL: a, status: .ready),
        ]
        let receipt = try BatchRenamer.execute(plan: swapPlan)
        #expect(try String(contentsOf: a, encoding: .utf8) == "contents-of-b")
        #expect(try String(contentsOf: b, encoding: .utf8) == "contents-of-a")

        try BatchRenamer.undo(receipt)
        #expect(try String(contentsOf: a, encoding: .utf8) == "contents-of-a")
        #expect(try String(contentsOf: b, encoding: .utf8) == "contents-of-b")
    }

    @Test func smartNameSuggesterUsesDocumentTextAndFeedsBatchRenamer() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let txt = dir.appending(path: "IMG_999.txt")
        try Data("Acme Corp Invoice #420 Total $199".utf8).write(to: txt)

        let fakeClient = ScriptedChatClient(isAvailable: true, reason: .notEnabled) { _ in
            [.text("2026-11-14_Acme_Invoice_420")]
        }
        let suggested = await SmartNameSuggester.suggestStems(for: [txt], using: fakeClient)
        #expect(suggested[txt.standardizedFileURL.path] == "2026-11-14_Acme_Invoice_420")

        let plan = await BatchRenamer.plan(urls: [txt], template: "{Date}_{Name}", smartStemOverrides: suggested)
        #expect(plan.first?.proposedName == "2026-11-14_Acme_Invoice_420.txt")
    }

    @Test func exportCopierIsAtomicCollisionFreeAndHandlesExtensionlessNames() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcDir = dir.appending(path: "src", directoryHint: .isDirectory)
        let destDir = dir.appending(path: "dest", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let imageSource = srcDir.appending(path: "photo_clean.jpg")
        let bareSource = srcDir.appending(path: "README")
        try Data("clean-image".utf8).write(to: imageSource)
        try Data("clean-readme".utf8).write(to: bareSource)

        let existingImage = destDir.appending(path: "photo_clean.jpg")
        let existingBare = destDir.appending(path: "README")
        try Data("existing-image".utf8).write(to: existingImage)
        try Data("existing-readme".utf8).write(to: existingBare)

        let saved = try await MetadataExportCopier.copyFiles([imageSource, bareSource], to: destDir)
        #expect(saved.count == 2)
        #expect(saved[0].lastPathComponent == "photo_clean-2.jpg")
        #expect(saved[1].lastPathComponent == "README-2")
        #expect(try String(contentsOf: existingImage, encoding: .utf8) == "existing-image")
        #expect(try String(contentsOf: existingBare, encoding: .utf8) == "existing-readme")
        #expect(try String(contentsOf: saved[0], encoding: .utf8) == "clean-image")
        #expect(try String(contentsOf: saved[1], encoding: .utf8) == "clean-readme")

        let children = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
        #expect(!children.contains { $0.contains(".partial-") })
    }

    @Test func exportCopierRespectsCancellation() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appending(path: "photo_clean.jpg")
        let destDir = dir.appending(path: "dest", directoryHint: .isDirectory)
        try Data("clean-image".utf8).write(to: src)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let task = Task {
            try await MetadataExportCopier.copyFiles([src], to: destDir)
        }
        task.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        let children = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
        #expect(!children.contains { $0.contains(".partial-") })
    }
}
