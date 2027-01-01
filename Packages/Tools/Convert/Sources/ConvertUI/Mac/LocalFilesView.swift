#if os(macOS)
    import AppCore
    import AppUI
    import Convert
    import LocalLibrary
    import QuickLook
    import SwiftUI

    /// The Local Files screen: the grid under a savings header. Filters, counts and Share live in the toolbar and the
    /// subtitle. Media-type filters reuse it.
    struct LocalFilesView: View {
        @Bindable var model: ConvertModel
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var studioToast

        var body: some View {
            @Bindable var browser = model.browser
            let sections = model.sections
            Group {
                if model.library.items.isEmpty {
                    if model.library.isScanning {
                        ProgressView("Adding files…")
                            .padding(density.cardPadding + 4)
                            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                    } else {
                        LocalFilesWelcome(
                            error: model.library.persistenceError,
                            addFiles: { model.isImporterPresented = true },
                            openPhotos: { model.selection = .photosVideos },
                            onDropURLs: handleDroppedURLs
                        )
                    }
                } else {
                    content(browser: browser, sections: sections)
                }
            }
            .navigationSubtitle(subtitle)
            .quickLookPreview($model.quickLookURL, in: model.quickLookURLs)
        }

        private func handleDroppedURLs(_ urls: [URL]) -> Bool {
            let importable = ImportDropGuard.importable(urls, isInternalDragActive: InternalDrag.isActive)
            guard !importable.isEmpty else { return false }
            StudioHaptics.lightImpact()
            model.addFiles(importable)
            let message =
                importable.count == 1
                ? "Added 1 item to Local Files"
                : "Added \(importable.count) items to Local Files"
            studioToast?.show(
                message,
                systemImage: "plus.circle.fill",
                tint: .indigo
            )
            return true
        }

        @ViewBuilder
        private func content(browser: LibraryBrowser, sections: [MediaSection<VideoItem>]) -> some View {
            @Bindable var browser = browser
            Group {
                if sections.isEmpty {
                    // Only the empty state fills the middle; the header stays put.
                    Group {
                        if browser.quality.isActive && browser.search.isEmpty {
                            NoMatchingVideos { browser.quality = QualityFilter() }
                        } else {
                            ContentUnavailableView.search(text: browser.search)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    MediaGrid(
                        sections: sections, selection: $browser.selection, name: \.name,
                        dragFile: { $0.isAvailable ? $0.fileURL : nil },
                        actions: MediaGridActions(open: model.openLocal, quickLook: model.toggleQuickLook)
                    ) { item, state in
                        LibraryTile(
                            item: item, state: state, thumbnails: model.thumbnailSource,
                            presetOverride: model.presetOverrides.shownOverride(
                                for: item.id, default: model.preset
                            )?.displayName,
                            savingsBadge: LibraryInsight.savingsBadge(
                                for: item, preset: model.effectivePreset(for: item),
                                imageSpec: model.imageAdvanced.spec
                            ),
                            jobStatus: model.jobStatus(for: item)
                        ).equatable()
                            .contextMenu { TileMenu(model: model, item: item) }
                    }
                    .onDeleteCommand { model.removeSelectionFromLibrary() }
                }
            }
            // The header and a problem note sit in the system's bars, so the grid scrolls under them.
            .safeAreaBar(edge: .top) {
                VStack(spacing: 0) {
                    HStack {
                        MediaKindPicker(selection: $browser.mediaFilter)
                            .frame(maxWidth: 260)
                        Spacer()
                    }
                    .padding(.horizontal, density.cardPadding)
                    .padding(.top, density.rowVerticalPadding + 2)
                    SavingsHeader(
                        couldFree: model.couldFreeShown, totalBytes: browser.snapshot.totalBytes,
                        availableCount: browser.snapshot.items.count(where: \.isAvailable)
                    ) {
                        PresetPicker("Quality Preset", selection: $model.preset, options: Preset.allCases) {
                            $0.displayName
                        }
                    }
                    StorageBarLoader(
                        items: browser.snapshot.items, preset: model.effectivePreset(for:),
                        presetKey: AnyHashable([AnyHashable(model.preset), AnyHashable(model.presetOverrides)])
                    )
                }
                .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density.rowVerticalPadding)
            }
            .safeAreaBar(edge: .bottom) {
                if model.isPreparingToQueue || !model.queuedJobs.isEmpty || model.library.persistenceError != nil {
                    VStack(spacing: 0) {
                        if model.isPreparingToQueue || !model.queuedJobs.isEmpty {
                            MacActiveQueueBanner(model: model)
                        }
                        if let error = model.library.persistenceError {
                            LibraryProblemNote(text: error)
                        }
                    }
                }
            }
        }

        /// "218 of 1,203 videos · 29.8 GB · 3 selected, 1.2 GB"; what is still being read goes at the end.
        private var subtitle: String {
            guard !model.library.items.isEmpty else { return "" }
            let total = model.badgeFilter.map { model.library.badgeCounts[$0] ?? 0 } ?? model.library.items.count
            return model.subtitle(
                for: model.browser, total: total, selected: model.selectedItems,
                activity: model.library.isScanning ? "Scanning…" : nil
            )
        }
    }

    private struct LocalFilesWelcome: View {
        let error: String?
        let addFiles: () -> Void
        let openPhotos: () -> Void
        let onDropURLs: ([URL]) -> Bool

        @Environment(\.studioDensity) private var density
        @State private var isDropTargeted = false

        var body: some View {
            VStack(spacing: density.sectionSpacing) {
                StudioHeroDropCanvas(
                    title: "Drop Videos or Images Here",
                    subtitle: "Nothing changes until you add items to the queue. "
                        + "Converted copies keep dates, locations, and camera details.",
                    systemImage: "film.stack",
                    tint: .indigo,
                    badges: ["4K HEVC", "ProRes", "HDR", "RAW", "PNG / WebP"],
                    primaryButtonTitle: "Choose Files…",
                    secondaryButtonTitle: "Open Photos",
                    isTargeted: isDropTargeted,
                    onPrimaryAction: addFiles,
                    onSecondaryAction: openPhotos
                )
                .dropDestination(for: URL.self) { urls, _ in
                    onDropURLs(urls)
                } isTargeted: { targeted in
                    isDropTargeted = targeted
                }

                HStack(spacing: 14) {
                    trustNote(
                        "Originals stay untouched unless you choose Replace",
                        systemImage: "shield.checkered"
                    )
                    trustNote(
                        "Verified copy before moving originals to Trash",
                        systemImage: "checkmark.seal"
                    )
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: 640)
            .padding(density.cardPadding + 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom) {
                if let error { LibraryProblemNote(text: error) }
            }
        }

        private func trustNote(_ text: String, systemImage: String) -> some View {
            Label(text, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .accessibilityElement(children: .combine)
        }
    }

    /// A tile's context menu; each item acts on the selection when the tile is part of it, else on that tile.
    private struct TileMenu: View {
        let model: ConvertModel
        let item: VideoItem

        private var hasAvailableTarget: Bool {
            model.contextTargets(clicked: item).contains(where: \.isAvailable)
        }

        var body: some View {
            Button("Add to Queue", systemImage: "plus") { model.addToQueue(clicked: item) }
                .disabled(!model.canAddToQueue(clicked: item))
            Button("Compress…", systemImage: "rectangle.compress.vertical") { model.compressClicked(item) }
                .disabled(!model.canAddToQueue(clicked: item))
            Divider()
            if model.isAskAvailable {
                Button("Ask About This…", systemImage: "sparkles") { model.askAbout(item) }
                Divider()
            }
            Button("Open", systemImage: "arrow.up.forward.app") { model.openLocal(clicked: item) }
                .disabled(!hasAvailableTarget)
            Button("Show in Finder", systemImage: "folder") {
                let urls = model.contextTargets(clicked: item).filter(\.isAvailable).compactMap(\.fileURL)
                model.host.reveal(urls)
            }
            .disabled(!hasAvailableTarget)
            // Space does the same for the selection (the grid's own key handling).
            Button("Quick Look", systemImage: "eye") { model.quickLook(clicked: item) }
                .disabled(!hasAvailableTarget)
            ShareLink(items: model.shareURLs(clicked: item)) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            .disabled(!hasAvailableTarget)
            Divider()
            Button("Remove from Library", systemImage: "minus.circle") { model.removeFromLibrary(clicked: item) }
        }
    }

    /// The quality filters hide every video in the collection.
    struct NoMatchingVideos: View {
        let clear: () -> Void
        @Environment(\.studioDensity) private var density

        var body: some View {
            VStack(spacing: 12) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("No Matching Videos")
                    .font(.headline)
                Text("No videos here match these filters.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Clear Filters") {
                    StudioHaptics.selection()
                    clear()
                }
                .buttonStyle(.bordered)
                .help("Reset active quality filters")
            }
            .padding(density.cardPadding + 8)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .padding(density.cardPadding)
        }
    }

    /// A read or save problem, as a quiet note above the bottom edge: the symbol carries the colour, the text doesn't.
    struct LibraryProblemNote: View {
        let text: String
        @Environment(\.studioDensity) private var density

        var body: some View {
            Label {
                Text(text).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            .font(.caption)
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .orange)
            .padding(.horizontal, density.cardPadding)
            .padding(.bottom, density.rowVerticalPadding)
            .accessibilityElement(children: .combine)
        }
    }
#endif
