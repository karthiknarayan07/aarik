import AppCore
import AppKit
import AppUI
import AudioTool
import CleanerTool
import FileLabTool
import MetadataTool
import PDFTool
import SwiftUI
import UniformTypeIdentifiers

/// Unified Studio Launchpad rendered above Mac Home: instant ⌘K jump bar, Drop-Anywhere router,
/// pinned & recent quick-launch tiles, and 1-click access to Drop Shelf and Workflows.
struct MacHomeHeaderView: View {
    let shell: MacShell
    @AppStorage("home.launchpadExpanded") private var isExpanded = true
    @State private var isDropTargeted = false
    @State private var isPickingFiles = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            topActionBar
            if let pending = shell.pendingWindowDrop {
                windowDropActionBar(pending)
            }
            if isExpanded {
                toolGrid
                if !recentPills.isEmpty {
                    recentStrip
                }
                if !shell.recentOutputs.entries.isEmpty {
                    recentOutputsStrip
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.clear,
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
                .padding(6)
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            shell.handleWindowDrop(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .fileImporter(
            isPresented: $isPickingFiles,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                shell.handleWindowDrop(urls)
            }
        }
    }

    private var topActionBar: some View {
        HStack(spacing: 10) {
            Button {
                shell.openCommandPalette()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    Text("Jump to any tool, action, or workflow…")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("⌘K")
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 5))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .help("Open Quick Launcher (⌘K)")

            Button {
                isPickingFiles = true
            } label: {
                Label(
                    isDropTargeted ? "Release to Route" : "Drop Files…",
                    systemImage: "arrow.down.doc"
                )
                .font(.callout.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    isDropTargeted ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                    in: .rect(cornerRadius: 9)
                )
            }
            .buttonStyle(.plain)
            .help("Drop or choose any video, image, PDF, audio, or archive")

            Button {
                shell.openRecipesStudio()
            } label: {
                Label("Recipes", systemImage: "flowchart")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.purple)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.purple.opacity(0.12), in: .rect(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .help("Open Workflow Recipes Studio (⇧⌘R)")

            Button {
                shell.toggleDropShelf()
            } label: {
                Label("Shelf", systemImage: "tray.and.arrow.down")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(shell.isDropShelfVisible ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        shell.isDropShelfVisible
                            ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12),
                        in: .rect(cornerRadius: 9)
                    )
            }
            .buttonStyle(.plain)
            .help("Toggle Floating Drop Shelf (⇧⌘D)")

            Button {
                shell.openContinuityDrop()
            } label: {
                Label("Nearby", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.teal)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.teal.opacity(0.12), in: .rect(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .help("Open Offline Continuity Drop to send or receive files with nearby devices")

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(.quaternary.opacity(0.55), in: .circle)
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse Tool Launchpad" : "Expand Tool Launchpad")
            .accessibilityLabel(isExpanded ? "Collapse Tool Launchpad" : "Expand Tool Launchpad")
        }
    }

    private func windowDropActionBar(_ pending: UniversalDropPartition) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(
                    pending.hasAnySupported
                        ? "\(pending.summaryText) ready"
                        : "\(pending.unsupported.count) file(s) ready",
                    systemImage: "sparkles"
                )
                .font(.callout.weight(.semibold))
                Spacer()
                Button {
                    shell.clearPendingWindowDrop()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss dropped files")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !pending.convertibleMedia.isEmpty {
                        dropChip("Shrink Media", systemImage: "film", tint: .blue) {
                            shell.runWindowDropMedia()
                        }
                    }
                    if !pending.images.isEmpty {
                        dropChip("Image Studio", systemImage: "wand.and.stars.inverse", tint: .purple) {
                            shell.routeWindowDropToFileLab(action: .imageStudio)
                        }
                    }
                    if pending.pdfs.count >= 2 {
                        dropChip("Merge PDFs", systemImage: "doc.on.doc", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .merge)
                        }
                    }
                    if !pending.pdfs.isEmpty {
                        dropChip("Organize Pages", systemImage: "rectangle.grid.2x2", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .organize)
                        }
                        dropChip("Compress PDF", systemImage: "arrow.down.circle", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .compress)
                        }
                        dropChip("OCR PDF", systemImage: "doc.text.viewfinder", tint: .orange) {
                            shell.routeWindowDropPDFs(to: .ocr)
                        }
                    }
                    if !pending.audioCapable.isEmpty {
                        dropChip("Transcribe", systemImage: "waveform", tint: .teal) {
                            shell.routeWindowDropAudio(to: .transcribe)
                        }
                        dropChip("Convert Audio", systemImage: "music.note", tint: .teal) {
                            shell.routeWindowDropAudio(to: .convert)
                        }
                    }
                    if pending.hasAnySupported {
                        dropChip("Strip Metadata", systemImage: "shield.checkered", tint: .green) {
                            shell.routeWindowDropToMetadata(action: .scrub)
                        }
                    }
                    dropChip("Clean ZIP / File Lab", systemImage: "archivebox", tint: .indigo) {
                        shell.routeWindowDropToFileLab(action: .archive)
                    }
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
    }

    private func dropChip(
        _ title: String, systemImage: String, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(tint.gradient, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private var toolGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 138, maximum: 200), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(orderedTiles) { tile in
                let pinned = shell.toolUsage.isPinned(tile.toolID)
                Button {
                    shell.openTool(id: tile.toolID)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: tile.systemImage)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(tile.tint.gradient, in: .circle)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(tile.title)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if pinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(tile.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 10))
                    .contentShape(.rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Open \(tile.title)") {
                        shell.openTool(id: tile.toolID)
                    }
                    Button(pinned ? "Unpin from Front" : "Pin to Front") {
                        shell.toolUsage.togglePin(toolID: tile.toolID)
                    }
                    if !tile.quickPages.isEmpty {
                        Divider()
                        ForEach(tile.quickPages, id: \.page) { quick in
                            Button(quick.label) {
                                shell.openTool(id: tile.toolID, page: quick.page)
                            }
                        }
                    }
                }
            }
        }
    }

    private var recentStrip: some View {
        HStack(spacing: 6) {
            Text("Recent:")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(recentPills) { pill in
                        Button {
                            shell.openTool(id: pill.toolID, page: pill.page)
                        } label: {
                            Label(pill.title, systemImage: pill.systemImage)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.quaternary.opacity(0.6), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recentOutputsStrip: some View {
        let items = Array(shell.recentOutputs.entries.prefix(3))
        return HStack(spacing: 8) {
            Text("Outputs:")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { record in
                        let existing = shell.recentOutputs.existingURLs(for: record)
                        Button {
                            if !existing.isEmpty {
                                NSWorkspace.shared.activateFileViewerSelecting(existing)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: existing.isEmpty ? "doc.questionmark" : "folder.fill")
                                    .font(.caption2)
                                    .foregroundStyle(existing.isEmpty ? Color.secondary : Color.accentColor)
                                Text(record.actionTitle)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                if record.bytesSaved > 0 {
                                    Text("-\(ByteFormat.string(record.bytesSaved))")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary.opacity(0.6), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .disabled(existing.isEmpty)
                        .help(existing.isEmpty ? "Output moved or deleted" : "Reveal in Finder")
                    }
                }
            }
            Button("Clear") {
                shell.recentOutputs.clear()
            }
            .font(.caption2)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    private var orderedTiles: [LaunchpadTile] {
        let base: [LaunchpadTile] = [
            LaunchpadTile(
                toolID: shell.convert.tool.id,
                title: shell.convert.tool.title,
                subtitle: "Shrink & Trim",
                systemImage: shell.convert.tool.systemImage,
                tint: .blue,
                quickPages: []
            ),
            LaunchpadTile(
                toolID: DocumentTool().id,
                title: "PDF",
                subtitle: "Organize, Compress & Compare",
                systemImage: DocumentTool().systemImage,
                tint: .orange,
                quickPages: [
                    ("Organize Pages", PDFAction.organize.id),
                    ("Compare PDFs", PDFAction.compare.id),
                    ("Compress PDF", PDFAction.compress.id),
                    ("Merge PDFs", PDFAction.merge.id),
                    ("OCR PDF", PDFAction.ocr.id),
                ]
            ),
            LaunchpadTile(
                toolID: AudioTool().id,
                title: "Audio",
                subtitle: "Transcribe & Convert",
                systemImage: AudioTool().systemImage,
                tint: .teal,
                quickPages: [
                    ("Transcribe Offline", AudioAction.transcribe.id),
                    ("Convert Audio", AudioAction.convert.id),
                ]
            ),
            LaunchpadTile(
                toolID: MetadataTool().id,
                title: "Privacy",
                subtitle: "Audit, Scrub & Rename",
                systemImage: MetadataTool().systemImage,
                tint: .green,
                quickPages: [
                    ("Scrub Metadata", MetadataAction.scrub.id),
                    ("Inspect & Audit", MetadataAction.inspect.id),
                    ("Batch Rename", MetadataAction.rename.id),
                ]
            ),
            LaunchpadTile(
                toolID: CleanerTool().id,
                title: "Cleaner",
                subtitle: "Space, Diff & Duplicates",
                systemImage: CleanerTool().systemImage,
                tint: .pink,
                quickPages: [
                    ("Storage Audit", CleanerAction.storageAudit.id),
                    ("Compare Folders", CleanerAction.folderDiff.id),
                    ("Find Duplicates", CleanerAction.duplicates.id),
                ]
            ),
            LaunchpadTile(
                toolID: FileLabTool().id,
                title: "File Lab",
                subtitle: "Image Studio, Resize & Dev",
                systemImage: FileLabTool().systemImage,
                tint: .indigo,
                quickPages: [
                    ("Screenshot & Image Studio", FileLabAction.imageStudio.id),
                    ("Batch Resize & Crop", FileLabAction.batchResize.id),
                    ("Text & Dev Utils", FileLabAction.devUtils.id),
                    ("Clean Archive", FileLabAction.archive.id),
                    ("QR & Barcodes", FileLabAction.qrStudio.id),
                ]
            ),
        ].filter { tile in shell.visibleTools.contains { $0.id == tile.toolID } }

        let byID = Dictionary(uniqueKeysWithValues: base.map { ($0.toolID, $0) })
        return shell.toolUsage.orderedToolIDs(from: base.map(\.toolID)).compactMap { byID[$0] }
    }

    private var recentPills: [RecentPill] {
        let tilesByID = Dictionary(uniqueKeysWithValues: orderedTiles.map { ($0.toolID, $0) })
        return shell.toolUsage.recentEntries.prefix(4).compactMap { entry in
            guard let tile = tilesByID[entry.toolID] else { return nil }
            let suffix = entry.page.map { " · \($0.capitalized)" } ?? ""
            return RecentPill(
                id: entry.id,
                toolID: entry.toolID,
                page: entry.page,
                title: "\(tile.title)\(suffix)",
                systemImage: tile.systemImage
            )
        }
    }
}

private struct LaunchpadTile: Identifiable {
    let toolID: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let quickPages: [(label: String, page: String)]
    var id: String { toolID }
}

private struct RecentPill: Identifiable {
    let id: String
    let toolID: String
    let page: String?
    let title: String
    let systemImage: String
}
