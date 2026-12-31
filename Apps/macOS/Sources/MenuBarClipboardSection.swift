import AppCore
import AppServices
import AppUI
import AudioTool
import FileLabTool
import MetadataTool
import PDFTool
import SwiftUI

/// Inline contextual action router shown in the menu bar popover when PDFs, audio, mixed, or general files are dropped.
struct MenuBarDropRouterCard: View {
    let pending: UniversalDropPartition
    let shell: MacShell
    let close: () -> Void

    private var allDroppedCount: Int {
        pending.convertibleMedia.count + pending.pdfs.count + pending.audio.count + pending.unsupported.count
    }

    private var headerTitle: String {
        if pending.hasAnySupported { return pending.summaryText }
        return allDroppedCount == 1 ? "1 File Ready" : "\(allDroppedCount) Files Ready"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(headerTitle, systemImage: "tray.and.arrow.down.fill")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Button("Clear") {
                    shell.clearPendingDrop()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            if !pending.convertibleMedia.isEmpty {
                let count = pending.convertibleMedia.count
                let label = count == 1 ? "Shrink 1 Media File" : "Shrink \(count) Media Files"
                Button {
                    shell.runPendingMedia()
                } label: {
                    Label(label, systemImage: "arrow.down.right.and.arrow.up.left")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if !pending.pdfs.isEmpty {
                pdfButtons
            }
            if !pending.audioCapable.isEmpty {
                audioButtons
            }

            HStack(spacing: 6) {
                if pending.hasAnySupported {
                    Button {
                        close()
                        shell.routePendingToMetadata(action: .scrub)
                    } label: {
                        Label("Strip Metadata", systemImage: "shield.checkered")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                if allDroppedCount > 0 {
                    Button {
                        close()
                        shell.routePendingToFileLab(action: .archive)
                    } label: {
                        Label("ZIP / Vault", systemImage: "archivebox")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    if allDroppedCount == 1 {
                        Button {
                            close()
                            shell.routePendingToFileLab(action: .checksum)
                        } label: {
                            Label("Hash", systemImage: "checkmark.seal")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button {
                            let allURLs =
                                pending.convertibleMedia + pending.pdfs + pending.audio + pending.unsupported
                            shell.clearPendingDrop()
                            close()
                            shell.presentInstantHUD(with: allURLs)
                        } label: {
                            Label("Instant HUD", systemImage: "bolt.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
        }
        .controlModule()
    }

    private var pdfButtons: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("PDF Actions")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                actionChip(action: .compress, title: "Compress")
                actionChip(action: .ocr, title: "OCR Text")
                actionChip(action: .lock, title: "Lock")
            }
            HStack(spacing: 6) {
                actionChip(action: .organize, title: "Organize")
                if pending.pdfs.count > 1 {
                    actionChip(action: .merge, title: "Merge All")
                }
            }
        }
    }

    private var audioButtons: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Audio Actions")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                audioChip(action: .transcribe, title: "Transcribe")
                audioChip(action: .convert, title: "Convert")
                audioChip(action: .trim, title: "Trim")
            }
        }
    }

    private func actionChip(action: PDFAction, title: String) -> some View {
        Button(title) {
            close()
            shell.routePendingPDFs(to: action)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func audioChip(action: AudioAction, title: String) -> some View {
        Button(title) {
            close()
            shell.routePendingAudio(to: action)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

/// Control Center quick toggles (Drop Shelf, Auto Clipboard, Autopilot status) and instant clipboard actions.
struct MenuBarClipboardSection: View {
    let shell: MacShell
    @Bindable var guardModel: ClipboardGuard
    let close: () -> Void

    private var activeAutopilotCount: Int {
        shell.folderWatcher.rules.filter(\.isEnabled).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                controlTogglePill(
                    title: "Drop Shelf",
                    subtitle: shell.isDropShelfVisible ? "Shown" : "Hidden",
                    systemImage: "tray.and.arrow.down.fill",
                    isOn: shell.isDropShelfVisible,
                    tint: .blue
                ) {
                    close()
                    shell.toggleDropShelf()
                }
                controlTogglePill(
                    title: "Auto Clipboard",
                    subtitle: guardModel.isAutoOptimizeEnabled ? "On" : "Off",
                    systemImage: "doc.on.clipboard.fill",
                    isOn: guardModel.isAutoOptimizeEnabled,
                    tint: .green
                ) {
                    guardModel.isAutoOptimizeEnabled.toggle()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        Task { await guardModel.optimizeCurrentClipboard(automatic: false) }
                    } label: {
                        Label("Shrink Clipboard", systemImage: "sparkles.rectangle.stack")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(guardModel.isWorking)

                    Button {
                        Task { await guardModel.extractTextToClipboard() }
                    } label: {
                        Label("OCR Clipboard", systemImage: "text.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(guardModel.isWorking)
                }

                if let status = guardModel.statusMessage {
                    HStack(spacing: 6) {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        if guardModel.canRestoreOriginal {
                            Button("Undo") {
                                _ = guardModel.restoreOriginalClipboard()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.medium))
                        }
                    }
                }

                if activeAutopilotCount > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.gearshape")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        let folderWord = activeAutopilotCount == 1 ? "folder" : "folders"
                        Text("Autopilot watching \(activeAutopilotCount) \(folderWord)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Manage…") {
                            close()
                            shell.openSettings()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    }
                }
            }
            .controlModule()
        }
    }

    private func controlTogglePill(
        title: String,
        subtitle: String,
        systemImage: String,
        isOn: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isOn ? .white : .secondary)
                    .frame(width: 28, height: 28)
                    .background(isOn ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.quaternary), in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(isOn ? 0.85 : 0.65), in: .rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitle)")
    }
}
