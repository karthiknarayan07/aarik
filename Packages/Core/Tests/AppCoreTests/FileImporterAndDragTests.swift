import AppCore
import Foundation
import Testing
import UniformTypeIdentifiers

@MainActor
struct FileImporterAndDragTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "FileImporterAndDragTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "FileImporterAndDragTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func importSourceCapabilitiesDetectsMediaAndFolderTypes() {
        let folderOnly = ImportSourceCapabilities(allowedContentTypes: [.folder])
        #expect(folderOnly.isFolderOnly)
        #expect(!folderOnly.supportsPhotoLibrary)
        #expect(!folderOnly.acceptsImages)
        #expect(!folderOnly.acceptsVideos)

        let imagesOnly = ImportSourceCapabilities(allowedContentTypes: [.png, .jpeg])
        #expect(!imagesOnly.isFolderOnly)
        #expect(imagesOnly.acceptsImages)
        #expect(!imagesOnly.acceptsVideos)
        #expect(imagesOnly.supportsPhotoLibrary)
        #expect(imagesOnly.photoLibraryButtonTitle == "Photo Library")

        let videosOnly = ImportSourceCapabilities(allowedContentTypes: [.movie])
        #expect(!videosOnly.acceptsImages)
        #expect(videosOnly.acceptsVideos)
        #expect(videosOnly.supportsPhotoLibrary)
        #expect(videosOnly.photoLibraryButtonTitle == "Video Library")

        let mixed = ImportSourceCapabilities(allowedContentTypes: [.movie, .image, .pdf, .audio, .data])
        #expect(mixed.acceptsImages)
        #expect(mixed.acceptsVideos)
        #expect(mixed.supportsPhotoLibrary)
        #expect(mixed.photoLibraryButtonTitle == "Photos & Videos")

        let pdfOnly = ImportSourceCapabilities(allowedContentTypes: [.pdf])
        #expect(!pdfOnly.isFolderOnly)
        #expect(!pdfOnly.supportsPhotoLibrary)
    }

    @Test func importSourceCapabilitiesFiltersExistingCompatibleURLs() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdf = dir.appending(path: "doc.pdf")
        let photo = dir.appending(path: "shot.png")
        let missing = dir.appending(path: "missing.pdf")
        let subfolder = dir.appending(path: "nested", directoryHint: .isDirectory)
        try Data("pdf".utf8).write(to: pdf)
        try Data("png".utf8).write(to: photo)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)

        let pdfMatches = ImportSourceCapabilities.compatibleURLs(
            from: [pdf, pdf, photo, missing, subfolder],
            allowedContentTypes: [.pdf]
        )
        #expect(pdfMatches == [pdf])

        let folderMatches = ImportSourceCapabilities.compatibleURLs(
            from: [pdf, subfolder, missing],
            allowedContentTypes: [.folder]
        )
        #expect(folderMatches == [subfolder])

        let anyItemMatches = ImportSourceCapabilities.compatibleURLs(
            from: [pdf, photo, missing],
            allowedContentTypes: [.item]
        )
        #expect(anyItemMatches == [pdf, photo])
    }

    @Test func dragCompatibilityMatchesSupportedAndRejectsUnsupportedTools() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdf = dir.appending(path: "invoice.pdf")
        let image = dir.appending(path: "photo.jpg")
        let video = dir.appending(path: "clip.mov")
        let audio = dir.appending(path: "memo.m4a")
        let zip = dir.appending(path: "bundle.zip")
        let csv = dir.appending(path: "sales.csv")
        let md = dir.appending(path: "notes.md")
        let manifest = dir.appending(path: "checksums.sha256")
        let folder = dir.appending(path: "folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // PDF compatibility
        #expect(StudioToolInputCompatibility.supports(urls: [pdf], toolID: "pdf", page: "compress"))
        #expect(StudioToolInputCompatibility.supports(urls: [pdf], toolID: "pdf", page: "batchOCR"))
        #expect(StudioToolInputCompatibility.supports(urls: [pdf], toolID: "metadata", page: "scrub"))
        #expect(StudioToolInputCompatibility.supports(urls: [pdf], toolID: "filelab", page: "archive"))
        #expect(!StudioToolInputCompatibility.supports(urls: [pdf], toolID: "pdf", page: "scan"))
        #expect(!StudioToolInputCompatibility.supports(urls: [pdf], toolID: "pdf", page: "imagesToPDF"))
        #expect(!StudioToolInputCompatibility.supports(urls: [pdf], toolID: "audio", page: "transcribe"))
        #expect(!StudioToolInputCompatibility.supports(urls: [pdf], toolID: "downscale-video", page: "files"))
        #expect(!StudioToolInputCompatibility.supports(urls: [pdf], toolID: "filelab", page: "image-studio"))

        // Image compatibility
        #expect(StudioToolInputCompatibility.supports(urls: [image], toolID: "downscale-video", page: "files"))
        #expect(StudioToolInputCompatibility.supports(urls: [image], toolID: "pdf", page: "imagesToPDF"))
        #expect(StudioToolInputCompatibility.supports(urls: [image], toolID: "pdf", page: nil))
        #expect(StudioToolInputCompatibility.supports(urls: [image], toolID: "filelab", page: "batch-resize"))
        #expect(!StudioToolInputCompatibility.supports(urls: [image], toolID: "pdf", page: "merge"))
        #expect(!StudioToolInputCompatibility.supports(urls: [image], toolID: "audio", page: "convert"))
        #expect(!StudioToolInputCompatibility.supports(urls: [image], toolID: "downscale-video", page: "photos"))
        #expect(!StudioToolInputCompatibility.supports(urls: [image], toolID: "downscale-video", page: "completed"))

        // Video & Audio compatibility
        #expect(StudioToolInputCompatibility.supports(urls: [video], toolID: "audio", page: "transcribe"))
        #expect(StudioToolInputCompatibility.supports(urls: [video], toolID: "filelab", page: "video-trim"))
        #expect(!StudioToolInputCompatibility.supports(urls: [video], toolID: "pdf", page: "compress"))
        #expect(StudioToolInputCompatibility.supports(urls: [audio], toolID: "audio", page: "trim"))
        #expect(!StudioToolInputCompatibility.supports(urls: [audio], toolID: "downscale-video", page: "files"))

        // Specialized FileLab, Metadata, Cleaner compatibility
        #expect(StudioToolInputCompatibility.supports(urls: [zip], toolID: "filelab", page: "archive-peek"))
        #expect(StudioToolInputCompatibility.supports(urls: [csv], toolID: "filelab", page: "data-table"))
        #expect(StudioToolInputCompatibility.supports(urls: [md], toolID: "pdf", page: "docToPDF"))
        #expect(StudioToolInputCompatibility.supports(urls: [manifest], toolID: "filelab", page: "checksum-manifest"))
        #expect(StudioToolInputCompatibility.supports(urls: [folder], toolID: "cleaner", page: "folderDiff"))
        #expect(StudioToolInputCompatibility.supports(urls: [zip], toolID: "metadata", page: "rename"))
        #expect(!StudioToolInputCompatibility.supports(urls: [folder], toolID: "cleaner", page: "photosAudit"))

        // Suite-level supportsAny
        #expect(
            StudioToolInputCompatibility.supportsAny(
                urls: [audio],
                toolID: "audio",
                pages: ["transcribe", "convert", "trim"]
            )
        )
        #expect(
            !StudioToolInputCompatibility.supportsAny(
                urls: [audio],
                toolID: "downscale-video",
                pages: ["photos", "files", "queue", "completed"]
            )
        )
    }

    @Test func dragSessionTracksActiveFileURLsAndResetsCleanly() {
        let session = StudioDragSession()
        #expect(!session.isActive)
        #expect(session.primaryFileName.isEmpty)

        // Non-file URLs are ignored.
        session.begin(urls: [URL(string: "https://example.com/file.pdf")!])
        #expect(!session.isActive)

        let fileA = URL(filePath: "/tmp/output-a.pdf")
        let fileB = URL(filePath: "/tmp/output-b.pdf")
        session.begin(urls: [fileA, fileB])
        #expect(session.isActive)
        #expect(session.activeURLs == [fileA, fileB])
        #expect(session.primaryFileName == "output-a.pdf")

        session.end()
        #expect(!session.isActive)
        #expect(session.activeURLs.isEmpty)
    }

    @Test func recentOutputsStoreFindsExistingAndContainedFiles() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let nested = dir.appending(path: "export", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let savedFile = nested.appending(path: "result.pdf")
        let missingFile = nested.appending(path: "deleted.pdf")
        let unrelatedDir = dir.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)
        try Data("ok".utf8).write(to: savedFile)

        let store = RecentOutputsStore(defaults: makeDefaults())
        store.record(
            toolID: "pdf",
            actionTitle: "Compress PDF",
            outputs: [savedFile, missingFile],
            inputCount: 1
        )

        #expect(store.allExistingURLs() == [savedFile])
        #expect(store.contains(url: savedFile))
        #expect(!store.contains(url: unrelatedDir.appending(path: "x.pdf")))
        #expect(store.containsAnyFile(in: nested))
        #expect(!store.containsAnyFile(in: unrelatedDir))
    }

    @Test func fileImporterCoordinatorRoutesSourcesAndCompletesCleanly() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let savedPDF = dir.appending(path: "merged.pdf")
        try Data("pdf".utf8).write(to: savedPDF)

        let coordinator = FileImporterCoordinator(recentOutputsProvider: { [savedPDF] })
        var received: [URL] = []
        var dismissCount = 0

        // Folder-only requests always go directly to Files.
        coordinator.present(
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false,
            onCompletion: { if case .success(let urls) = $0 { received = urls } },
            onDismiss: { dismissCount += 1 }
        )
        #expect(coordinator.stage == .files)
        #expect(coordinator.isPresented)
        #expect(!coordinator.isChoosingSource)
        coordinator.handleCancellation()
        #expect(coordinator.stage == .idle)
        #expect(coordinator.activeRequest == nil)
        #expect(dismissCount == 1)

        // Multi-source request with compatible recent output or media types.
        coordinator.present(
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: true,
            onCompletion: { if case .success(let urls) = $0 { received = urls } },
            onDismiss: { dismissCount += 1 }
        )
        #expect(coordinator.compatibleRecentOutputs == [savedPDF])
        #if os(iOS)
            #expect(coordinator.stage == .choosingSource)
            #expect(coordinator.isChoosingSource)
            // Selecting Files keeps activeRequest alive during sheet dismissal.
            coordinator.selectFilesSource()
            #expect(coordinator.stage == .transitioningToFiles)
            #expect(coordinator.activeRequest != nil)
            #expect(!coordinator.isChoosingSource)
        #else
            #expect(coordinator.stage == .files)
        #endif

        coordinator.handleCompletion(.success([savedPDF]))
        #expect(received == [savedPDF])
        #expect(coordinator.stage == .idle)
        #expect(coordinator.activeRequest == nil)
        #expect(dismissCount == 2)
    }
}
