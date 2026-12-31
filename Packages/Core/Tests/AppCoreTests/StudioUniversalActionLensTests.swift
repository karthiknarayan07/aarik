import AppCore
import Foundation
import Testing

@Suite("StudioUniversalActionLens")
struct StudioUniversalActionLensTests {
    @Test func emptyInputProducesEmptyPlan() {
        let plan = StudioUniversalActionLensEngine.plan(for: [])
        #expect(plan.fileCount == 0)
        #expect(plan.suggestions.isEmpty)
    }

    @Test func singleVideoSuggestsVideoEditingAndPrivacyActions() {
        let urls = [URL(filePath: "/tmp/sunset-4k.mov")]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 Video ready")
        #expect((4...6).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .mediaOptimize)
        #expect(kinds.contains(.videoCrop))
        #expect(kinds.contains(.videoStoryboard))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(!kinds.contains(.dropShelf))
    }

    @Test func singleImageSuggestsImageStudioResizeAndPalette() {
        let urls = [URL(filePath: "/tmp/portrait.heic")]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 Photo ready")
        #expect((4...6).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .imageStudio)
        #expect(kinds.contains(.batchResize))
        #expect(kinds.contains(.colorPalette))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(!kinds.contains(.photoCollage))
    }

    @Test func multipleImagesPrioritizePhotoCollageAndBatchResize() {
        let urls = [
            URL(filePath: "/tmp/shot-1.jpg"),
            URL(filePath: "/tmp/shot-2.png"),
            URL(filePath: "/tmp/shot-3.heic"),
            URL(filePath: "/tmp/shot-4.webp"),
        ]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 4)
        #expect(plan.summary == "4 Photos ready")
        #expect((4...6).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.contains(.photoCollage))
        #expect(kinds.contains(.batchResize))
        #expect(kinds.first == .photoCollage)
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
    }

    @Test func singlePDFSuggestsCompressOrganizeFillFormAndPrivacy() {
        let urls = [URL(filePath: "/tmp/contract.pdf")]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 PDF ready")
        #expect((4...6).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .pdfCompress)
        #expect(kinds.contains(.pdfOrganize))
        #expect(kinds.contains(.pdfFillForm))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(!kinds.contains(.pdfMerge))
    }

    @Test func multiplePDFsPrioritizeMergeAndBatchOCR() {
        let urls = [
            URL(filePath: "/tmp/invoice-1.pdf"),
            URL(filePath: "/tmp/invoice-2.pdf"),
            URL(filePath: "/tmp/invoice-3.pdf"),
        ]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 3)
        #expect(plan.summary == "3 PDFs ready")
        #expect((4...6).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(Array(kinds.prefix(2)) == [.pdfMerge, .pdfBatchOCR])
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
    }

    @Test func mixedFilesSuggestCrossSuiteArchivePrivacyAndContinuity() {
        let urls = [
            URL(filePath: "/tmp/clip.mp4"),
            URL(filePath: "/tmp/still.png"),
            URL(filePath: "/tmp/notes.pdf"),
            URL(filePath: "/tmp/voice.m4a"),
            URL(filePath: "/tmp/readme.txt"),
        ]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 5)
        #expect(plan.summary == "5 Mixed Files")
        #expect((4...6).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.contains(.cleanArchive))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
    }

    @Test func includeMacShelfToggleAppendsDropShelfWithoutExceedingCap() {
        let cases: [[URL]] = [
            [URL(filePath: "/tmp/clip.mov")],
            [URL(filePath: "/tmp/a.jpg"), URL(filePath: "/tmp/b.jpg")],
            [URL(filePath: "/tmp/doc.pdf")],
            [URL(filePath: "/tmp/doc1.pdf"), URL(filePath: "/tmp/doc2.pdf")],
            [URL(filePath: "/tmp/clip.mp4"), URL(filePath: "/tmp/doc.pdf")],
        ]

        for urls in cases {
            let withoutShelf = StudioUniversalActionLensEngine.plan(for: urls, includeMacShelf: false)
            let withShelf = StudioUniversalActionLensEngine.plan(for: urls, includeMacShelf: true)

            #expect(!withoutShelf.suggestions.map(\.kind).contains(.dropShelf))
            #expect(withShelf.suggestions.map(\.kind).contains(.dropShelf))
            #expect((4...6).contains(withShelf.suggestions.count))
            #expect(Set(withShelf.suggestions.map(\.id)).count == withShelf.suggestions.count)
        }
    }

    @Test func unknownFileExtensionStillReturnsHelpfulActions() {
        let urls = [URL(filePath: "/tmp/dataset.bin")]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 File ready")
        #expect((4...6).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.contains(.cleanArchive))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
    }
}
