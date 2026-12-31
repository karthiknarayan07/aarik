import AppCore
import AppKit
import AudioTool
import CleanerTool
import FileLabTool
import MetadataTool
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

/// Floating always-on-top shelf for dragging files from any app and picking a contextual action.
@MainActor
final class FloatingDropShelfController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private let shell: MacShell
    private let state = FloatingDropShelfState()

    init(shell: MacShell) {
        self.shell = shell
        super.init()
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func hide() {
        panel?.orderOut(nil)
        state.clear()
        shell.isDropShelfVisible = false
    }

    func show() {
        if panel == nil {
            let newPanel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 248),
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
            newPanel.delegate = self
            newPanel.contentView = NSHostingView(rootView: FloatingDropShelfView(shell: shell, state: state))

            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let frame = screen.visibleFrame
                let origin = NSPoint(x: frame.maxX - 320, y: frame.midY - 124)
                newPanel.setFrameOrigin(origin)
            }
            newPanel.setFrameAutosaveName("drop-shelf")
            panel = newPanel
        }
        panel?.orderFrontRegardless()
        shell.isDropShelfVisible = true
    }

    func windowWillClose(_ notification: Notification) {
        state.clear()
        shell.isDropShelfVisible = false
    }
}

@MainActor
@Observable
private final class FloatingDropShelfState {
    var partition: UniversalDropPartition?
    var allURLs: [URL] = []

    func accept(urls: [URL], partition: UniversalDropPartition) {
        self.allURLs = urls
        self.partition = partition
    }

    func clear() {
        partition = nil
        allURLs = []
    }
}

private struct FloatingDropShelfView: View {
    let shell: MacShell
    @Bindable var state: FloatingDropShelfState
    @State private var isTargeted = false

    private var headerTitle: String {
        guard let partition = state.partition else { return "Drop Any File Here" }
        if partition.hasAnySupported { return partition.summaryText }
        let count = state.allURLs.count
        return count == 1 ? "1 File Ready" : "\(count) Files Ready"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let partition = state.partition, !state.allURLs.isEmpty {
                HStack {
                    Label(headerTitle, systemImage: "tray.full.fill")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        state.clear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear dropped files")
                    .accessibilityLabel("Clear dropped files")
                }

                ScrollView {
                    VStack(spacing: 6) {
                        if !partition.convertibleMedia.isEmpty {
                            let count = partition.convertibleMedia.count
                            let label = count == 1 ? "Shrink Media File" : "Shrink \(count) Media Files"
                            shelfButton(label, systemImage: "arrow.down.circle.fill", tint: .blue) {
                                let urls = partition.convertibleMedia
                                state.clear()
                                shell.runFromMenuBar(urls)
                            }
                        }
                        if !partition.pdfs.isEmpty {
                            if partition.pdfs.count > 1 {
                                shelfButton("Merge PDFs", systemImage: "doc.on.doc.fill", tint: .orange) {
                                    let urls = partition.pdfs
                                    state.clear()
                                    shell.openPDF(PDFServiceRequest(action: .merge, urls: urls))
                                }
                            }
                            shelfButton("Compress PDF", systemImage: "doc.fill", tint: .orange) {
                                let urls = partition.pdfs
                                state.clear()
                                shell.openPDF(PDFServiceRequest(action: .compress, urls: urls))
                            }
                            shelfButton("OCR PDF", systemImage: "doc.text.viewfinder", tint: .orange) {
                                let urls = partition.pdfs
                                state.clear()
                                shell.openPDF(PDFServiceRequest(action: .ocr, urls: urls))
                            }
                        }
                        if !partition.audioCapable.isEmpty {
                            shelfButton("Transcribe Audio", systemImage: "waveform", tint: .teal) {
                                let urls = partition.audioCapable
                                state.clear()
                                shell.audio.receive(urls: urls, action: .transcribe)
                                shell.requestedToolRoute = MacToolRoute(
                                    toolID: AudioTool().id, page: AudioAction.transcribe.id)
                                shell.showMainWindow()
                            }
                        }
                        let scrubbable = partition.convertibleMedia + partition.pdfs + partition.audio
                        if !scrubbable.isEmpty {
                            shelfButton("Strip Private Metadata", systemImage: "shield.checkered", tint: .green) {
                                state.clear()
                                shell.routeToMetadata(urls: scrubbable, action: .scrub)
                            }
                        }
                        shelfButton("Create Clean ZIP / Vault", systemImage: "archivebox.fill", tint: .indigo) {
                            let urls = state.allURLs
                            state.clear()
                            shell.routeToFileLab(urls: urls, action: .archive)
                        }
                        if state.allURLs.count == 1 {
                            shelfButton("Verify Checksum", systemImage: "checkmark.seal.fill", tint: .indigo) {
                                let urls = state.allURLs
                                state.clear()
                                shell.routeToFileLab(urls: urls, action: .checksum)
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
                    Text("Videos, photos, PDFs, audio, or any file to zip or hash.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Choose Files…", action: chooseFiles)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(width: 300, height: 248)
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            ingest(urls)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
    }

    private func ingest(_ urls: [URL]) {
        Task {
            let classified = await Task.detached(priority: .userInitiated) {
                UniversalDropClassifier.partition(urls)
            }.value
            state.accept(urls: urls, partition: classified)
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.item]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        NSApp.activate()
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            let urls = panel.urls
            Task { @MainActor in ingest(urls) }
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
