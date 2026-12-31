import AppCore
import AppServices
import AudioTool
import FileLabTool
import Foundation
import MetadataTool
import PDFTool

extension MacShell {
    func startAutopilot() {
        folderWatcher.start { [weak self] urls, rule in
            self?.handleAutopilotDiscovery(urls: urls, rule: rule)
        }
    }

    private func handleAutopilotDiscovery(urls: [URL], rule: WatchedFolderRule) {
        switch rule.action {
        case .shrinkMedia, .compressVideosOnly, .compressImagesOnly:
            runFromMenuBar(urls)
        case .scrubMetadata:
            routeToMetadata(urls: urls, action: .scrub)
        }
    }

    func routeToMetadata(urls: [URL], action: MetadataAction) {
        metadata.receive(urls: urls, action: action)
        requestedToolRoute = MacToolRoute(toolID: MetadataTool().id, page: action.id)
        showMainWindow()
    }

    func routeToFileLab(urls: [URL], action: FileLabAction) {
        fileLab.receive(urls: urls, action: action)
        requestedToolRoute = MacToolRoute(toolID: FileLabTool().id, page: action.id)
        showMainWindow()
    }

    func toggleDropShelf() {
        dropShelf.toggle()
        isDropShelfVisible = dropShelf.isVisible
    }

    /// Routes files dropped onto the menu bar icon or its popover: pure media starts immediately in the
    /// background, whereas PDFs, audio, or mixed batches open the popover with 1-click contextual actions.
    func handleMenuBarDrop(_ urls: [URL]) {
        Task {
            let partition = await Task.detached(priority: .userInitiated) {
                UniversalDropClassifier.partition(urls)
            }.value

            if partition.isMediaOnly {
                pendingDrop = nil
                runFromMenuBar(partition.convertibleMedia)
                return
            }

            if partition.hasAnySupported || !partition.unsupported.isEmpty {
                pendingDrop = partition
                if !isStatusPopoverVisible {
                    openMenuBarPopover?()
                }
                return
            }

            runFromMenuBar(urls)
        }
    }

    func routePendingPDFs(to action: PDFAction) {
        guard let pending = pendingDrop, !pending.pdfs.isEmpty else { return }
        pendingDrop = nil
        openPDF(PDFServiceRequest(action: action, urls: pending.pdfs))
    }

    func routePendingAudio(to action: AudioAction) {
        guard let pending = pendingDrop, !pending.audioCapable.isEmpty else { return }
        pendingDrop = nil
        audio.receive(urls: pending.audioCapable, action: action)
        requestedToolRoute = MacToolRoute(toolID: AudioTool().id, page: action.id)
        showMainWindow()
    }

    func routePendingToMetadata(action: MetadataAction = .scrub) {
        guard let pending = pendingDrop else { return }
        let urls = pending.convertibleMedia + pending.pdfs + pending.audio
        guard !urls.isEmpty else { return }
        pendingDrop = nil
        routeToMetadata(urls: urls, action: action)
    }

    func routePendingToFileLab(action: FileLabAction = .archive) {
        guard let pending = pendingDrop else { return }
        let urls = pending.convertibleMedia + pending.pdfs + pending.audio + pending.unsupported
        guard !urls.isEmpty else { return }
        pendingDrop = nil
        routeToFileLab(urls: urls, action: action)
    }

    func runPendingMedia() {
        guard let pending = pendingDrop, !pending.convertibleMedia.isEmpty else { return }
        pendingDrop = nil
        runFromMenuBar(pending.convertibleMedia)
    }

    func clearPendingDrop() {
        pendingDrop = nil
    }

    /// Classifies files dropped onto the main window Home launchpad off the main actor.
    func handleWindowDrop(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            let partition = await Task.detached(priority: .userInitiated) {
                UniversalDropClassifier.partition(urls)
            }.value
            pendingWindowDrop = partition
        }
    }

    func routeWindowDropPDFs(to action: PDFAction) {
        guard let pending = pendingWindowDrop, !pending.pdfs.isEmpty else { return }
        pendingWindowDrop = nil
        toolUsage.recordLaunch(toolID: DocumentTool().id, page: action.id)
        openPDF(PDFServiceRequest(action: action, urls: pending.pdfs))
    }

    func routeWindowDropAudio(to action: AudioAction) {
        guard let pending = pendingWindowDrop, !pending.audioCapable.isEmpty else { return }
        pendingWindowDrop = nil
        toolUsage.recordLaunch(toolID: AudioTool().id, page: action.id)
        audio.receive(urls: pending.audioCapable, action: action)
        requestedToolRoute = MacToolRoute(toolID: AudioTool().id, page: action.id)
        showMainWindow()
    }

    func routeWindowDropToMetadata(action: MetadataAction = .scrub) {
        guard let pending = pendingWindowDrop else { return }
        let urls = pending.convertibleMedia + pending.pdfs + pending.audio
        guard !urls.isEmpty else { return }
        pendingWindowDrop = nil
        toolUsage.recordLaunch(toolID: MetadataTool().id, page: action.id)
        routeToMetadata(urls: urls, action: action)
    }

    func routeWindowDropToFileLab(action: FileLabAction = .archive) {
        guard let pending = pendingWindowDrop else { return }
        let urls = pending.convertibleMedia + pending.pdfs + pending.audio + pending.unsupported
        guard !urls.isEmpty else { return }
        pendingWindowDrop = nil
        toolUsage.recordLaunch(toolID: FileLabTool().id, page: action.id)
        routeToFileLab(urls: urls, action: action)
    }

    func runWindowDropMedia() {
        guard let pending = pendingWindowDrop, !pending.convertibleMedia.isEmpty else { return }
        pendingWindowDrop = nil
        toolUsage.recordLaunch(toolID: convert.tool.id)
        runFromMenuBar(pending.convertibleMedia)
    }

    func clearPendingWindowDrop() {
        pendingWindowDrop = nil
    }
}
