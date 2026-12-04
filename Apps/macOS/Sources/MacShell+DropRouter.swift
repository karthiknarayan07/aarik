import AppCore
import AppServices
import AudioTool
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

    func toggleDropShelf() {
        dropShelf.toggle()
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

            if partition.hasAnySupported {
                pendingDrop = partition
                if !isStatusPopoverVisible {
                    openMenuBarPopover?()
                }
                return
            }

            // Unsupported drop keeps existing short status-board notice behavior.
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

    func runPendingMedia() {
        guard let pending = pendingDrop, !pending.convertibleMedia.isEmpty else { return }
        pendingDrop = nil
        runFromMenuBar(pending.convertibleMedia)
    }

    func clearPendingDrop() {
        pendingDrop = nil
    }
}
