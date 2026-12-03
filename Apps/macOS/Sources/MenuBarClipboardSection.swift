import AppCore
import AppServices
import AppUI
import AudioTool
import PDFTool
import SwiftUI

/// Inline contextual action router shown in the menu bar popover when PDFs, audio, or mixed files are dropped.
struct MenuBarDropRouterCard: View {
    let pending: UniversalDropPartition
    let shell: MacShell
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(pending.summaryText, systemImage: "tray.and.arrow.down.fill")
                    .font(.callout.weight(.semibold))
                Spacer()
                Button("Clear") {
                    shell.clearPendingDrop()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            if !pending.pdfs.isEmpty {
                pdfButtons
            }
            if !pending.audioCapable.isEmpty && (!pending.audio.isEmpty || pending.isPDFOnly == false) {
                if !pending.audio.isEmpty {
                    audioButtons
                }
            }
            if !pending.convertibleMedia.isEmpty {
                Button {
                    shell.runPendingMedia()
                } label: {
                    Label(
                        "Shrink \(pending.convertibleMedia.count) Media Files",
                        systemImage: "arrow.down.right.and.arrow.up.left"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .controlSize(.small)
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

/// Menu Bar popover module for instant clipboard image optimization, metadata stripping, and offline Vision OCR.
struct MenuBarClipboardSection: View {
    @Bindable var guardModel: ClipboardGuard

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Clipboard Tools", systemImage: "doc.on.clipboard")
                    .font(.callout.weight(.semibold))
                Spacer()
                Toggle("Auto", isOn: $guardModel.isAutoOptimizeEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityLabel("Auto-optimize clipboard images")
            }

            HStack(spacing: 6) {
                Button {
                    Task { await guardModel.optimizeCurrentClipboard(automatic: false) }
                } label: {
                    Label("Shrink Image", systemImage: "sparkles.rectangle.stack")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(guardModel.isWorking)

                Button {
                    Task { await guardModel.extractTextToClipboard() }
                } label: {
                    Label("OCR Text", systemImage: "text.viewfinder")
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
        }
        .controlModule()
    }
}
