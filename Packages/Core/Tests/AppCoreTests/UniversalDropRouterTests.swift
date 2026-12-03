import Foundation
import Testing

@testable import AppCore

@Suite struct UniversalDropRouterTests {
    private func makeTempDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(
            path: "drop-router-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func hoverChecksAcceptMediaPDFsAndAudio() {
        #expect(UniversalDropClassifier.looksSupported(URL(filePath: "/tmp/clip.mov")))
        #expect(UniversalDropClassifier.looksSupported(URL(filePath: "/tmp/photo.png")))
        #expect(UniversalDropClassifier.looksSupported(URL(filePath: "/tmp/scan.pdf")))
        #expect(UniversalDropClassifier.looksSupported(URL(filePath: "/tmp/memo.m4a")))
        #expect(UniversalDropClassifier.looksSupported(URL(filePath: "/tmp/track.flac")))
        #expect(!UniversalDropClassifier.looksSupported(URL(filePath: "/tmp/readme.txt")))
        #expect(!UniversalDropClassifier.looksSupported(URL(filePath: "/tmp/folder/", directoryHint: .isDirectory)))
    }

    @Test func providersCheckDistinguishesSupportedFromPlainText() {
        #expect(UniversalDropClassifier.providersMightHoldSupportedFiles([["com.adobe.pdf"]]))
        #expect(UniversalDropClassifier.providersMightHoldSupportedFiles([["public.mpeg-4-audio"]]))
        #expect(UniversalDropClassifier.providersMightHoldSupportedFiles([["public.movie"]]))
        #expect(UniversalDropClassifier.providersMightHoldSupportedFiles([["public.file-url"]]))
        #expect(!UniversalDropClassifier.providersMightHoldSupportedFiles([["public.plain-text", "public.file-url"]]))
        #expect(!UniversalDropClassifier.providersMightHoldSupportedFiles([["public.folder", "public.file-url"]]))
    }

    @Test func partitionSeparatesVideosImagesPDFsAudioAndUnsupported() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let video = dir.appending(path: "video.mp4")
        let image = dir.appending(path: "photo.jpg")
        let pdf = dir.appending(path: "contract.pdf")
        let audio = dir.appending(path: "voice.m4a")
        let text = dir.appending(path: "notes.txt")
        let subfolder = dir.appending(path: "subfolder", directoryHint: .isDirectory)

        for file in [video, image, pdf, audio, text] {
            try Data("test".utf8).write(to: file)
        }
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)

        let partition = UniversalDropClassifier.partition([video, image, pdf, audio, text, subfolder])
        #expect(partition.videos == [video])
        #expect(partition.images == [image])
        #expect(partition.pdfs == [pdf])
        #expect(partition.audio == [audio])
        #expect(partition.unsupported.count == 2)
        #expect(partition.hasAnySupported)
        #expect(!partition.isMediaOnly)
        #expect(partition.audioCapable == [audio, video])
        #expect(partition.summaryText == "1 Video, 1 Image, 1 PDF, 1 Audio File")
    }

    @Test func mediaOnlyAndPDFOnlyFlagsAreAccurate() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let video = dir.appending(path: "a.mov")
        let pdf1 = dir.appending(path: "b.pdf")
        let pdf2 = dir.appending(path: "c.pdf")
        for file in [video, pdf1, pdf2] {
            try Data("x".utf8).write(to: file)
        }

        let mediaOnly = UniversalDropClassifier.partition([video])
        #expect(mediaOnly.isMediaOnly)
        #expect(!mediaOnly.isPDFOnly)

        let pdfOnly = UniversalDropClassifier.partition([pdf1, pdf2])
        #expect(pdfOnly.isPDFOnly)
        #expect(!pdfOnly.isMediaOnly)
        #expect(pdfOnly.summaryText == "2 PDFs")
    }
}
