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
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .mediaOptimize)
        #expect(kinds.contains(.videoCrop))
        #expect(kinds.contains(.videoStoryboard))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(!kinds.contains(.dropShelf))
    }

    @Test func singleImageSuggestsImageStudioResizeExifFrameAndPalette() {
        let urls = [URL(filePath: "/tmp/portrait.heic")]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 Photo ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .imageStudio)
        #expect(kinds.contains(.batchResize))
        #expect(kinds.contains(.exifFrameWatermark))
        #expect(kinds.contains(.colorPalette))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(!kinds.contains(.photoCollage))
    }

    @Test func multipleImagesPrioritizePhotoCollageBatchResizeAndExifFrame() {
        let urls = [
            URL(filePath: "/tmp/shot-1.jpg"),
            URL(filePath: "/tmp/shot-2.png"),
            URL(filePath: "/tmp/shot-3.heic"),
            URL(filePath: "/tmp/shot-4.webp"),
        ]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 4)
        #expect(plan.summary == "4 Photos ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .photoCollage)
        #expect(kinds.contains(.batchResize))
        #expect(kinds.contains(.exifFrameWatermark))
        #expect(kinds.contains(.imageStudio))
        #expect(kinds.contains(.colorPalette))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
    }

    @Test func singlePDFSuggestsCompressOrganizeTablesOutlineOCRAndFillForm() {
        let urls = [URL(filePath: "/tmp/contract.pdf")]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 PDF ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .pdfCompress)
        #expect(kinds.contains(.pdfOrganize))
        #expect(kinds.contains(.extractPDFTables))
        #expect(kinds.contains(.editPDFOutline))
        #expect(kinds.contains(.pdfBatchOCR))
        #expect(kinds.contains(.pdfFillForm))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(!kinds.contains(.pdfMerge))
    }

    @Test func multiplePDFsPrioritizeMergeBatchOCRAndTables() {
        let urls = [
            URL(filePath: "/tmp/invoice-1.pdf"),
            URL(filePath: "/tmp/invoice-2.pdf"),
            URL(filePath: "/tmp/invoice-3.pdf"),
        ]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 3)
        #expect(plan.summary == "3 PDFs ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(Array(kinds.prefix(2)) == [.pdfMerge, .pdfBatchOCR])
        #expect(kinds.contains(.extractPDFTables))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
    }

    @Test func singleZIPArchivePrioritizesArchivePeekChecksumAndContinuity() {
        let zipURL = URL(filePath: "/tmp/release-bundle.zip")
        let vaultURL = URL(filePath: "/tmp/encrypted-backup.aar")

        #expect(StudioUniversalActionLensEngine.classify(zipURL) == .zipArchive)
        #expect(StudioUniversalActionLensEngine.classify(vaultURL) == .other)

        let plan = StudioUniversalActionLensEngine.plan(for: [zipURL])
        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 ZIP Archive ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .archivePeek)
        #expect(kinds.contains(.checksum))
        #expect(kinds.contains(.continuityDrop))
        #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
    }

    @Test func multipleZIPArchivesSuggestArchivePeekChecksumAndCleanArchive() {
        let urls = [
            URL(filePath: "/tmp/part-1.zip"),
            URL(filePath: "/tmp/part-2.zip"),
        ]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 2)
        #expect(plan.summary == "2 ZIP Archives ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .archivePeek)
        #expect(kinds.contains(.checksum))
        #expect(kinds.contains(.cleanArchive))
        #expect(kinds.contains(.continuityDrop))
    }

    @Test func wave16ActionKindMetadataMatchesSuiteRoutes() {
        #expect(StudioLensActionKind.archivePeek.title == "Peek & Selective Extract")
        #expect(StudioLensActionKind.archivePeek.subtitle == "Inspect ZIP contents without unpacking")
        #expect(StudioLensActionKind.archivePeek.systemImage == "doc.zipper")
        #expect(StudioLensActionKind.archivePeek.toolID == "filelab")
        #expect(StudioLensActionKind.archivePeek.page == "archive-peek")

        #expect(StudioLensActionKind.extractPDFTables.title == "Extract Tables & Invoices")
        #expect(StudioLensActionKind.extractPDFTables.subtitle == "Export PDF tables to CSV, Excel TSV, or JSON")
        #expect(StudioLensActionKind.extractPDFTables.systemImage == "tablecells.fill")
        #expect(StudioLensActionKind.extractPDFTables.toolID == "pdf")
        #expect(StudioLensActionKind.extractPDFTables.page == "extractTables")

        #expect(StudioLensActionKind.editPDFOutline.title == "Edit Outline & Split Chapters")
        #expect(StudioLensActionKind.editPDFOutline.subtitle == "Edit bookmarks or split PDF by chapter")
        #expect(StudioLensActionKind.editPDFOutline.systemImage == "list.bullet.indent")
        #expect(StudioLensActionKind.editPDFOutline.toolID == "pdf")
        #expect(StudioLensActionKind.editPDFOutline.page == "outlineEditor")

        #expect(StudioLensActionKind.exifFrameWatermark.title == "EXIF Frame & Watermark")
        #expect(StudioLensActionKind.exifFrameWatermark.subtitle == "Add camera EXIF gallery frame or watermark")
        #expect(StudioLensActionKind.exifFrameWatermark.systemImage == "photo.artframe")
        #expect(StudioLensActionKind.exifFrameWatermark.toolID == "filelab")
        #expect(StudioLensActionKind.exifFrameWatermark.page == "watermark-frame")
    }

    @Test func wave22ActionKindMetadataMatchesSuiteRoutes() {
        #expect(StudioLensActionKind.dataTable.title == "Open in Data Table Studio")
        #expect(StudioLensActionKind.dataTable.subtitle == "Filter, sort, profile columns & convert CSV/TSV/JSON")
        #expect(StudioLensActionKind.dataTable.systemImage == "tablecells.badge.ellipsis")
        #expect(StudioLensActionKind.dataTable.toolID == "filelab")
        #expect(StudioLensActionKind.dataTable.page == "data-table")

        #expect(StudioLensActionKind.checksumManifest.title == "Folder Checksum Manifest")
        #expect(StudioLensActionKind.checksumManifest.subtitle == "Generate or verify SHA-256/512 folder manifests")
        #expect(StudioLensActionKind.checksumManifest.systemImage == "checkmark.seal.fill")
        #expect(StudioLensActionKind.checksumManifest.toolID == "filelab")
        #expect(StudioLensActionKind.checksumManifest.page == "checksum-manifest")
    }

    @Test func tabularDataFilesPrioritizeDataTableStudio() {
        let csvURL = URL(filePath: "/tmp/sales.csv")
        let tsvURL = URL(filePath: "/tmp/ledger.tsv")
        let jsonURL = URL(filePath: "/tmp/records.json")

        for url in [csvURL, tsvURL, jsonURL] {
            #expect(StudioUniversalActionLensEngine.classify(url) == .tabularData)

            let plan = StudioUniversalActionLensEngine.plan(for: [url])
            #expect(plan.fileCount == 1)
            #expect(plan.summary == "1 Data Table ready")
            #expect((4...8).contains(plan.suggestions.count))

            let kinds = plan.suggestions.map(\.kind)
            #expect(kinds.first == .dataTable)
            #expect(kinds.contains(.checksum))
            #expect(kinds.contains(.cleanArchive))
            #expect(kinds.contains(.continuityDrop))
            #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
        }

        let multiPlan = StudioUniversalActionLensEngine.plan(for: [csvURL, tsvURL])
        #expect(multiPlan.summary == "2 Data Tables ready")
        #expect(multiPlan.suggestions.first?.kind == .dataTable)
    }

    @Test func checksumManifestFilesPrioritizeFolderChecksumManifest() {
        let sha256URL = URL(filePath: "/tmp/release.sha256")
        let sha512URL = URL(filePath: "/tmp/release.sha512")

        for url in [sha256URL, sha512URL] {
            #expect(StudioUniversalActionLensEngine.classify(url) == .checksumManifest)

            let plan = StudioUniversalActionLensEngine.plan(for: [url])
            #expect(plan.fileCount == 1)
            #expect(plan.summary == "1 Checksum Manifest ready")
            #expect((4...8).contains(plan.suggestions.count))

            let kinds = plan.suggestions.map(\.kind)
            #expect(kinds.first == .checksumManifest)
            #expect(kinds.contains(.checksum))
            #expect(kinds.contains(.continuityDrop))
            #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
        }
    }

    @Test func singleFolderIncludesChecksumManifestAlongsideArchiveAndPrivacy() {
        let folderURL = URL(filePath: "/tmp/delivery-folder", directoryHint: .isDirectory)
        #expect(StudioUniversalActionLensEngine.classify(folderURL) == .other)

        let plan = StudioUniversalActionLensEngine.plan(for: [folderURL])
        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 Folder ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.first == .cleanArchive)
        #expect(kinds.contains(.checksumManifest))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
        #expect(Set(plan.suggestions.map(\.id)).count == plan.suggestions.count)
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
        #expect((4...8).contains(plan.suggestions.count))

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
            [URL(filePath: "/tmp/archive.zip")],
            [URL(filePath: "/tmp/table.csv")],
            [URL(filePath: "/tmp/checksums.sha256")],
            [URL(filePath: "/tmp/export-dir", directoryHint: .isDirectory)],
            [URL(filePath: "/tmp/clip.mp4"), URL(filePath: "/tmp/doc.pdf")],
        ]

        for urls in cases {
            let withoutShelf = StudioUniversalActionLensEngine.plan(for: urls, includeMacShelf: false)
            let withShelf = StudioUniversalActionLensEngine.plan(for: urls, includeMacShelf: true)

            #expect(!withoutShelf.suggestions.map(\.kind).contains(.dropShelf))
            #expect(withShelf.suggestions.map(\.kind).contains(.dropShelf))
            #expect((4...8).contains(withShelf.suggestions.count))
            #expect(Set(withShelf.suggestions.map(\.id)).count == withShelf.suggestions.count)
        }
    }

    @Test func unknownFileExtensionStillReturnsHelpfulActions() {
        let urls = [URL(filePath: "/tmp/dataset.bin")]
        let plan = StudioUniversalActionLensEngine.plan(for: urls)

        #expect(plan.fileCount == 1)
        #expect(plan.summary == "1 File ready")
        #expect((4...8).contains(plan.suggestions.count))

        let kinds = plan.suggestions.map(\.kind)
        #expect(kinds.contains(.cleanArchive))
        #expect(kinds.contains(.stripMetadata))
        #expect(kinds.contains(.continuityDrop))
    }
}
