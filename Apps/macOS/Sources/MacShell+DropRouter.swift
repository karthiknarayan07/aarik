import AppCore
import AudioTool
import Foundation
import PDFTool

extension MacShell {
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
