import AppCore
import Foundation
import SwiftUI
import Testing

@Suite("StudioFluidity")
struct StudioFluidityTests {
    // MARK: - StudioToastCenter

    @Test @MainActor func toastCenterShowSetsCurrentToastAndDismissClears() {
        let center = StudioToastCenter()
        #expect(center.currentToast == nil)

        center.show(
            "Saved to Folder",
            systemImage: "folder.fill",
            tint: .blue,
            duration: .seconds(10)
        )

        #expect(center.currentToast?.title == "Saved to Folder")
        #expect(center.currentToast?.systemImage == "folder.fill")
        #expect(center.currentToast?.tint == .blue)
        #expect(center.currentToast?.actionLabel == nil)

        center.dismiss()
        #expect(center.currentToast == nil)
    }

    @Test @MainActor func toastCenterReplacementCancelsPreviousAutoDismiss() async {
        let center = StudioToastCenter()
        center.show("First", duration: .milliseconds(40))
        center.show("Second", duration: .seconds(10))

        try? await Task.sleep(for: .milliseconds(120))
        #expect(center.currentToast?.title == "Second")

        center.dismiss()
        #expect(center.currentToast == nil)
    }

    @Test @MainActor func toastCenterAutoDismissesAfterDuration() async {
        let center = StudioToastCenter()
        center.show("Copied", duration: .milliseconds(40))
        #expect(center.currentToast?.title == "Copied")

        try? await Task.sleep(for: .milliseconds(150))
        #expect(center.currentToast == nil)
    }

    @Test @MainActor func toastCenterTriggerActionFiresCallbackOnceAndDismisses() {
        let center = StudioToastCenter()
        var invocations = 0

        center.show(
            "Archived",
            duration: .seconds(10),
            actionLabel: "Undo"
        ) {
            invocations += 1
        }

        #expect(center.currentToast?.actionLabel == "Undo")

        center.triggerAction()
        #expect(invocations == 1)
        #expect(center.currentToast == nil)

        center.triggerAction()
        #expect(invocations == 1)
    }

    @Test @MainActor func toastCenterTriggerActionPreservesFollowUpToast() {
        let center = StudioToastCenter()

        center.show("Removed", duration: .seconds(10), actionLabel: "Undo") {
            center.show("Restored", duration: .seconds(10))
        }

        center.triggerAction()
        #expect(center.currentToast?.title == "Restored")

        center.dismiss()
    }

    // MARK: - StudioNavigationHistory

    @Test @MainActor func navigationHistoryPushBackForwardAndClear() {
        let history = StudioNavigationHistory()
        #expect(history.entries.isEmpty)
        #expect(history.currentIndex == -1)
        #expect(history.current == nil)
        #expect(!history.canGoBack)
        #expect(!history.canGoForward)
        #expect(history.goBack() == nil)
        #expect(history.goForward() == nil)

        let home = StudioNavEntry(toolID: "home")
        let pdfMerge = StudioNavEntry(toolID: "pdf", page: "merge")
        let mediaTrim = StudioNavEntry(toolID: "media", page: "trim")

        history.record(home)
        history.record(pdfMerge)
        history.record(mediaTrim)

        #expect(history.entries == [home, pdfMerge, mediaTrim])
        #expect(history.currentIndex == 2)
        #expect(history.current == mediaTrim)
        #expect(history.canGoBack)
        #expect(!history.canGoForward)

        #expect(history.goBack() == pdfMerge)
        #expect(history.current == pdfMerge)
        #expect(history.canGoBack)
        #expect(history.canGoForward)

        #expect(history.goBack() == home)
        #expect(history.current == home)
        #expect(!history.canGoBack)
        #expect(history.canGoForward)
        #expect(history.goBack() == nil)

        #expect(history.goForward() == pdfMerge)
        #expect(history.goForward() == mediaTrim)
        #expect(history.goForward() == nil)
        #expect(!history.canGoForward)

        history.clear()
        #expect(history.entries.isEmpty)
        #expect(history.currentIndex == -1)
        #expect(history.current == nil)
    }

    @Test @MainActor func navigationHistoryIgnoresConsecutiveDuplicates() {
        let history = StudioNavigationHistory()
        let home = StudioNavEntry(toolID: "home")
        let pdf = StudioNavEntry(toolID: "pdf", page: "ocr")

        history.record(home)
        history.record(home)
        #expect(history.entries == [home])
        #expect(history.currentIndex == 0)

        history.record(pdf)
        history.record(pdf)
        #expect(history.entries == [home, pdf])
        #expect(history.currentIndex == 1)

        history.record(home)
        #expect(history.entries == [home, pdf, home])
        #expect(history.currentIndex == 2)
    }

    @Test @MainActor func navigationHistoryDropsForwardTailWhenRecordingAfterGoBack() {
        let history = StudioNavigationHistory()
        let first = StudioNavEntry(toolID: "home")
        let second = StudioNavEntry(toolID: "pdf", page: "organize")
        let third = StudioNavEntry(toolID: "media")
        let branch = StudioNavEntry(toolID: "fileLab", page: "devUtils")

        history.record(first)
        history.record(second)
        history.record(third)
        #expect(history.goBack() == second)

        history.record(branch)
        #expect(history.entries == [first, second, branch])
        #expect(history.current == branch)
        #expect(history.currentIndex == 2)
        #expect(history.canGoBack)
        #expect(!history.canGoForward)
    }

    @Test @MainActor func navigationHistoryCapsEntriesAtMaxEntries() {
        let history = StudioNavigationHistory()
        let overflow = 15
        let total = StudioNavigationHistory.maxEntries + overflow

        for index in 0..<total {
            history.record(StudioNavEntry(toolID: "tool-\(index)"))
        }

        #expect(history.entries.count == StudioNavigationHistory.maxEntries)
        #expect(history.currentIndex == StudioNavigationHistory.maxEntries - 1)
        #expect(history.entries.first == StudioNavEntry(toolID: "tool-\(overflow)"))
        #expect(history.current == StudioNavEntry(toolID: "tool-\(total - 1)"))
    }

    @Test func navEntryCodableRoundTrip() throws {
        let original = StudioNavEntry(toolID: "pdf", page: "batchOCR")
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(StudioNavEntry.self, from: encoded)
        #expect(decoded == original)
    }

    // MARK: - SmartPasteClassifier

    @Test func smartPasteRoutesJSONObjectAndArrayDirectlyToDevUtils() {
        let objectText = "  {\"studio\": true, \"count\": 3}  "
        #expect(
            SmartPasteClassifier.classify(urls: [], text: objectText)
                == .direct(.devUtils(text: "{\"studio\": true, \"count\": 3}"))
        )

        let arrayText = "\n[1, 2, 3]\n"
        #expect(
            SmartPasteClassifier.classify(urls: [], text: arrayText)
                == .direct(.devUtils(text: "[1, 2, 3]"))
        )

        let brokenJSON = "{not valid json}"
        #expect(
            SmartPasteClassifier.classify(urls: [], text: brokenJSON)
                == .choose(summary: "Text pasted", options: [.devUtils, .qrStudio], payload: .text(brokenJSON))
        )
    }

    @Test func smartPasteRoutesJWTDirectlyToDevUtils() {
        let jwt = [
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9",
            "eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IlN0dWRpbyJ9",
            "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c",
        ].joined(separator: ".")

        #expect(
            SmartPasteClassifier.classify(urls: [], text: "  \(jwt)\n")
                == .direct(.devUtils(text: jwt))
        )

        let twoParts = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ"
        #expect(
            SmartPasteClassifier.classify(urls: [], text: twoParts)
                == .choose(summary: "Text pasted", options: [.devUtils, .qrStudio], payload: .text(twoParts))
        )
    }

    @Test func smartPasteRoutesHTTPURLDirectlyToQRStudio() {
        let httpsURL = "https://example.com/studio?tab=tools"
        #expect(
            SmartPasteClassifier.classify(urls: [], text: " \(httpsURL) ")
                == .direct(.qrStudio(text: httpsURL))
        )

        let httpURL = "http://localhost:8080/health"
        #expect(
            SmartPasteClassifier.classify(urls: [], text: httpURL)
                == .direct(.qrStudio(text: httpURL))
        )

        let multiLine = "https://example.com\nhttps://example.org"
        #expect(
            SmartPasteClassifier.classify(urls: [], text: multiLine)
                == .choose(summary: "Text pasted", options: [.devUtils, .qrStudio], payload: .text(multiLine))
        )
    }

    @Test func smartPasteRoutesSingleAARFileDirectlyToVault() {
        let archive = URL(filePath: "/tmp/backup.aar")
        #expect(
            SmartPasteClassifier.classify(urls: [archive])
                == .direct(.fileLabVault(url: archive))
        )

        let secondArchive = URL(filePath: "/tmp/other.aar")
        #expect(
            SmartPasteClassifier.classify(urls: [archive, secondArchive])
                == .choose(
                    summary: "2 files pasted",
                    options: [.stripMetadata, .cleanArchive, .continuityDrop],
                    payload: .files([archive, secondArchive])
                )
        )
    }

    @Test func smartPasteRoutesSingleZIPDirectlyToArchivePeekAndMultipleZIPsToChoice() {
        let zip1 = URL(filePath: "/tmp/export.zip")
        let zip2 = URL(filePath: "/tmp/assets.zip")

        #expect(
            SmartPasteClassifier.classify(urls: [zip1])
                == .direct(.archivePeek(url: zip1))
        )
        #expect(
            SmartPasteClassifier.classify(urls: [zip1, zip2])
                == .choose(
                    summary: "2 ZIP archives pasted",
                    options: [.archivePeek, .cleanArchive, .continuityDrop],
                    payload: .files([zip1, zip2])
                )
        )
    }

    @Test func smartPasteClassifiesPDFsImagesVideosAndMixedFiles() {
        let pdf1 = URL(filePath: "/tmp/invoice.pdf")
        let pdf2 = URL(filePath: "/tmp/receipt.pdf")
        #expect(
            SmartPasteClassifier.classify(urls: [pdf1])
                == .choose(
                    summary: "1 PDF pasted",
                    options: [
                        .pdfCompress, .pdfOrganize, .extractTables, .outlineEditor,
                        .pdfBatchOCR, .stripMetadata, .continuityDrop,
                    ],
                    payload: .files([pdf1])
                )
        )
        #expect(
            SmartPasteClassifier.classify(urls: [pdf1, pdf2])
                == .choose(
                    summary: "2 PDFs pasted",
                    options: [.pdfMerge, .pdfBatchOCR, .stripMetadata, .cleanArchive, .continuityDrop],
                    payload: .files([pdf1, pdf2])
                )
        )

        let img1 = URL(filePath: "/tmp/photo.heic")
        let img2 = URL(filePath: "/tmp/banner.png")
        #expect(
            SmartPasteClassifier.classify(urls: [img1])
                == .choose(
                    summary: "1 image pasted",
                    options: [
                        .imageStudio, .batchResize, .watermarkFrame,
                        .colorPalette, .stripMetadata, .mediaStudio, .continuityDrop,
                    ],
                    payload: .files([img1])
                )
        )
        #expect(
            SmartPasteClassifier.classify(urls: [img1, img2])
                == .choose(
                    summary: "2 images pasted",
                    options: [
                        .imageStudio, .batchResize, .watermarkFrame,
                        .colorPalette, .stripMetadata, .mediaStudio, .continuityDrop,
                    ],
                    payload: .files([img1, img2])
                )
        )

        let vid1 = URL(filePath: "/tmp/clip.mov")
        let vid2 = URL(filePath: "/tmp/take2.mp4")
        #expect(
            SmartPasteClassifier.classify(urls: [vid1])
                == .choose(
                    summary: "1 video pasted",
                    options: [.mediaStudio, .videoCrop, .videoStoryboard, .stripMetadata, .continuityDrop],
                    payload: .files([vid1])
                )
        )
        #expect(
            SmartPasteClassifier.classify(urls: [vid1, vid2])
                == .choose(
                    summary: "2 videos pasted",
                    options: [.mediaStudio, .videoCrop, .videoStoryboard, .stripMetadata, .continuityDrop],
                    payload: .files([vid1, vid2])
                )
        )

        #expect(
            SmartPasteClassifier.classify(urls: [img1, pdf1])
                == .choose(
                    summary: "2 files pasted",
                    options: [.stripMetadata, .cleanArchive, .continuityDrop],
                    payload: .files([img1, pdf1])
                )
        )
    }

    @Test func smartPasteClassifiesClipboardImagePlainTextAndEmpty() {
        #expect(
            SmartPasteClassifier.classify(urls: [], hasImage: true)
                == .choose(
                    summary: "Clipboard image ready",
                    options: [
                        .imageStudio, .batchResize, .watermarkFrame,
                        .colorPalette, .stripMetadata, .continuityDrop,
                    ],
                    payload: .files([])
                )
        )

        #expect(
            SmartPasteClassifier.classify(urls: [], text: "  Meeting notes  ")
                == .choose(
                    summary: "Text pasted",
                    options: [.devUtils, .qrStudio],
                    payload: .text("Meeting notes")
                )
        )

        #expect(SmartPasteClassifier.classify(urls: [], text: "   \n\t  ") == .empty)
        #expect(SmartPasteClassifier.classify(urls: [], text: nil, hasImage: false) == .empty)
    }

    @Test func smartPasteRoutesSingleCSVTSVAndManifestFilesDirectly() {
        let csv = URL(filePath: "/tmp/table.csv")
        let tsv = URL(filePath: "/tmp/table.tsv")
        let sha256 = URL(filePath: "/tmp/folder.sha256")
        let sha512 = URL(filePath: "/tmp/folder.sha512")

        #expect(SmartPasteClassifier.classify(urls: [csv]) == .direct(.dataTable(url: csv)))
        #expect(SmartPasteClassifier.classify(urls: [tsv]) == .direct(.dataTable(url: tsv)))
        #expect(SmartPasteClassifier.classify(urls: [sha256]) == .direct(.checksumManifest(url: sha256)))
        #expect(SmartPasteClassifier.classify(urls: [sha512]) == .direct(.checksumManifest(url: sha512)))
    }

    @Test func smartPasteChoiceActionMetadataIsComplete() {
        let all = SmartPasteChoiceAction.allCases
        #expect(Set(all.map(\.id)).count == all.count)
        for action in all {
            #expect(!action.title.isEmpty)
            #expect(!action.systemImage.isEmpty)
        }
    }

    // MARK: - StudioOutputChainTarget

    @Test func outputChainTargetMetadataAndPlatformAvailability() {
        let all = StudioOutputChainTarget.allCases
        #expect(all.count == 11)
        #expect(Set(all.map(\.id)).count == all.count)

        #expect(StudioOutputChainTarget.archivePeek.title == "Archive Peek & Extract")
        #expect(StudioOutputChainTarget.archivePeek.systemImage == "doc.zipper")
        #expect(StudioOutputChainTarget.dataTable.title == "Data Table Studio")
        #expect(StudioOutputChainTarget.dataTable.systemImage == "tablecells.badge.ellipsis")
        #expect(StudioOutputChainTarget.checksumManifest.title == "Folder Checksum Manifest")
        #expect(StudioOutputChainTarget.checksumManifest.systemImage == "checkmark.seal.fill")
        #expect(StudioOutputChainTarget.extractTables.title == "Extract PDF Tables")
        #expect(StudioOutputChainTarget.extractTables.systemImage == "tablecells.fill")
        #expect(StudioOutputChainTarget.outlineEditor.title == "Edit PDF Outline")
        #expect(StudioOutputChainTarget.outlineEditor.systemImage == "list.bullet.indent")
        #expect(StudioOutputChainTarget.watermarkFrame.title == "EXIF Frame & Watermark")
        #expect(StudioOutputChainTarget.watermarkFrame.systemImage == "photo.artframe")

        for target in all {
            #expect(!target.title.isEmpty)
            #expect(!target.systemImage.isEmpty)
            #expect(target.isMacOnly == (target == .dropShelf))
        }

        let available = StudioOutputChainTarget.availableTargets
        #if os(macOS)
            #expect(available == all)
            #expect(available.contains(.dropShelf))
        #else
            #expect(!available.contains(.dropShelf))
            #expect(available.count == all.count - 1)
        #endif
    }

    @Test func outputChainTargetsFilterSmartlyByOutputFileType() {
        let zipTargets = StudioOutputChainTarget.targets(for: [URL(filePath: "/tmp/bundle.zip")])
        #expect(zipTargets.contains(.archivePeek))
        #expect(!zipTargets.contains(.dataTable))
        #expect(!zipTargets.contains(.checksumManifest))
        #expect(!zipTargets.contains(.extractTables))
        #expect(!zipTargets.contains(.outlineEditor))
        #expect(!zipTargets.contains(.watermarkFrame))

        let vaultTargets = StudioOutputChainTarget.targets(for: [URL(filePath: "/tmp/backup.aar")])
        #expect(!vaultTargets.contains(.archivePeek))
        #expect(!vaultTargets.contains(.dataTable))
        #expect(!vaultTargets.contains(.checksumManifest))
        #expect(!vaultTargets.contains(.extractTables))
        #expect(!vaultTargets.contains(.outlineEditor))
        #expect(!vaultTargets.contains(.watermarkFrame))

        let pdfTargets = StudioOutputChainTarget.targets(for: [URL(filePath: "/tmp/report.pdf")])
        #expect(pdfTargets.contains(.extractTables))
        #expect(pdfTargets.contains(.outlineEditor))
        #expect(!pdfTargets.contains(.archivePeek))
        #expect(!pdfTargets.contains(.dataTable))
        #expect(!pdfTargets.contains(.checksumManifest))
        #expect(!pdfTargets.contains(.watermarkFrame))

        let imageTargets = StudioOutputChainTarget.targets(for: [URL(filePath: "/tmp/frame.heic")])
        #expect(imageTargets.contains(.watermarkFrame))
        #expect(!imageTargets.contains(.archivePeek))
        #expect(!imageTargets.contains(.dataTable))
        #expect(!imageTargets.contains(.checksumManifest))
        #expect(!imageTargets.contains(.extractTables))
        #expect(!imageTargets.contains(.outlineEditor))

        for tabularPath in ["/tmp/export.csv", "/tmp/export.tsv", "/tmp/export.json"] {
            let targets = StudioOutputChainTarget.targets(for: [URL(filePath: tabularPath)])
            #expect(targets.contains(.dataTable))
            #expect(!targets.contains(.checksumManifest))
            #expect(!targets.contains(.archivePeek))
            #expect(!targets.contains(.extractTables))
        }

        let folderTargets = StudioOutputChainTarget.targets(
            for: [URL(filePath: "/tmp/exported-folder", directoryHint: .isDirectory)]
        )
        #expect(folderTargets.contains(.checksumManifest))
        #expect(!folderTargets.contains(.dataTable))
        #expect(!folderTargets.contains(.archivePeek))

        for manifestPath in ["/tmp/delivery.sha256", "/tmp/delivery.sha512"] {
            let targets = StudioOutputChainTarget.targets(for: [URL(filePath: manifestPath)])
            #expect(targets.contains(.checksumManifest))
            #expect(!targets.contains(.dataTable))
            #expect(!targets.contains(.archivePeek))
        }

        let videoTargets = StudioOutputChainTarget.targets(for: [URL(filePath: "/tmp/clip.mov")])
        #expect(!videoTargets.contains(.archivePeek))
        #expect(!videoTargets.contains(.dataTable))
        #expect(!videoTargets.contains(.checksumManifest))
        #expect(!videoTargets.contains(.extractTables))
        #expect(!videoTargets.contains(.outlineEditor))
        #expect(!videoTargets.contains(.watermarkFrame))
        #expect(videoTargets.contains(.stripMetadata))
        #expect(videoTargets.contains(.mediaStudio))
        #expect(videoTargets.contains(.cleanArchive))
        #expect(videoTargets.contains(.continuityDrop))

        let mixedTargets = StudioOutputChainTarget.targets(for: [
            URL(filePath: "/tmp/report.pdf"),
            URL(filePath: "/tmp/photo.png"),
        ])
        #expect(mixedTargets.contains(.extractTables))
        #expect(mixedTargets.contains(.outlineEditor))
        #expect(mixedTargets.contains(.watermarkFrame))
        #expect(!mixedTargets.contains(.archivePeek))
        #expect(!mixedTargets.contains(.dataTable))
        #expect(!mixedTargets.contains(.checksumManifest))

        #if os(macOS)
            #expect(videoTargets.contains(.dropShelf))
        #else
            #expect(!videoTargets.contains(.dropShelf))
        #endif
    }

    @Test @MainActor func outputChainActionInvokesHandler() {
        var receivedURLs: [URL] = []
        var receivedTarget: StudioOutputChainTarget?

        let action = StudioOutputChainAction { urls, target in
            receivedURLs = urls
            receivedTarget = target
        }

        let sample = URL(filePath: "/tmp/output.mp4")
        action([sample], target: .stripMetadata)

        #expect(receivedURLs == [sample])
        #expect(receivedTarget == .stripMetadata)
    }
}
