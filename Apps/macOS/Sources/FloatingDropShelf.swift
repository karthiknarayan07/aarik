import AppCore
import AppKit
import AudioTool
import CleanerTool
import MetadataTool
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

/// Floating always-on-top shelf for dragging files from any app and picking a contextual action.
@MainActor
final class FloatingDropShelfController {
    private var panel: NSPanel?
    private let shell: MacShell

    init(shell: MacShell) {
        self.shell = shell
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible {
            panel?.orderOut(nil)
        } else {
            show()
        }
    }

    func show() {
        if panel == nil {
            let newPanel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 290, height: 220),
                styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            newPanel.title = "\(AppInfo.displayName) Shelf"
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            newPanel.isMovableByWindowBackground = true
            newPanel.hidesOnDeactivate = false
            newPanel.contentView = NSHostingView(rootView: FloatingDropShelfView(shell: shell))

            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let frame = screen.visibleFrame
                let origin = NSPoint(x: frame.maxX - 310, y: frame.midY - 110)
                newPanel.setFrameOrigin(origin)
            }
            panel = newPanel
        }
        panel?.orderFrontRegardless()
    }
}

private struct FloatingDropShelfView: View {
    let shell: MacShell
    @State private var partition: UniversalDropPartition?
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let partition, partition.hasAnySupported {
                HStack {
                    Label(partition.summaryText, systemImage: "tray.full.fill")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        self.partition = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                ScrollView {
                    VStack(spacing: 6) {
                        if !partition.convertibleMedia.isEmpty {
                            shelfButton("Shrink Media", systemImage: "arrow.down.circle.fill", tint: .blue) {
                                let urls = partition.convertibleMedia
                                self.partition = nil
                                shell.runFromMenuBar(urls)
                            }
                        }
                        if !partition.pdfs.isEmpty {
                            shelfButton("Compress PDF", systemImage: "doc.fill", tint: .teal) {
                                let urls = partition.pdfs
                                self.partition = nil
                                shell.openPDF(PDFServiceRequest(action: .compress, urls: urls))
                            }
                            shelfButton("OCR PDF", systemImage: "doc.text.viewfinder", tint: .indigo) {
                                let urls = partition.pdfs
                                self.partition = nil
                                shell.openPDF(PDFServiceRequest(action: .ocr, urls: urls))
                            }
                        }
                        if !partition.audioCapable.isEmpty {
                            shelfButton("Transcribe Audio", systemImage: "waveform", tint: .teal) {
                                let urls = partition.audioCapable
                                self.partition = nil
                                shell.audio.receive(urls: urls, action: .transcribe)
                                shell.requestedToolRoute = MacToolRoute(
                                    toolID: AudioTool().id, page: AudioAction.transcribe.id)
                                shell.showMainWindow()
                            }
                        }
                        let allSupported = partition.convertibleMedia + partition.pdfs + partition.audio
                        if !allSupported.isEmpty {
                            shelfButton("Strip Private Metadata", systemImage: "shield.checkered", tint: .green) {
                                self.partition = nil
                                shell.routeToMetadata(urls: allSupported, action: .scrub)
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.largeTitle)
                        .foregroundStyle(isTargeted ? .blue : .secondary)
                    Text("Drop Any File Here")
                        .font(.headline)
                    Text("Videos, photos, PDFs, or audio recordings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(width: 290, height: 220)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for provider in providers {
                    let url: URL? = await withCheckedContinuation { continuation in
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
                    }
                    if let url { urls.append(url) }
                }
                let classified = await Task.detached(priority: .userInitiated) {
                    UniversalDropClassifier.partition(urls)
                }.value
                if classified.hasAnySupported {
                    self.partition = classified
                }
            }
            return true
        }
    }

    private func shelfButton(
        _ title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                    .foregroundStyle(tint)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}
