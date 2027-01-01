#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import LocalLibrary
    import QuickLook
    import SwiftUI

    /// iOS Local Files browser: imports videos or folders via `.studioFileImporter`, shows estimated savings, offers
    /// Grid and swipeable List views, and lets users pick media to queue (outputs saved to Documents or a folder).
    struct IOSLocalFilesView: View {
        @Bindable var model: ConvertModel
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var toast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var opened: UUID?
        @State private var isSelecting = false
        @State private var showsListLayout = false
        @Namespace private var zoom

        var body: some View {
            @Bindable var browser = model.browser
            let sections = model.sections
            Group {
                if model.library.items.isEmpty {
                    if model.library.isScanning {
                        ProgressView("Adding files…")
                    } else {
                        IOSLocalFilesWelcome(error: model.library.persistenceError) {
                            model.isImporterPresented = true
                        }
                    }
                } else {
                    content(browser: browser, sections: sections)
                }
            }
            .navigationTitle(IOSPage.files.title)
            .navigationSubtitle(subtitle)
            .toolbar {
                if !model.library.items.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            StudioHaptics.selection()
                            withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                                showsListLayout.toggle()
                            }
                        } label: {
                            Label(
                                showsListLayout ? "Grid View" : "List View",
                                systemImage: showsListLayout ? "square.grid.2x2" : "list.bullet"
                            )
                        }
                        .accessibilityIdentifier("files.layoutToggle")
                    }
                }
                IOSGridToolbar(browser: browser, shareURLs: model.shareURLs, isSelecting: $isSelecting)
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        StudioHaptics.lightImpact()
                        model.isImporterPresented = true
                    } label: {
                        Label("Add Files…", systemImage: "plus.circle")
                    }
                }
            }
            .assistantSearchable(
                search: model.assistant.localSearch, browser: browser, sidebarBadge: model.badgeFilter,
                shrunkIDs: { model.shrunkIDs(in: model.browser) }
            )
            .quickLookPreview($model.quickLookURL, in: model.quickLookURLs)
            .sensoryFeedback(.selection, trigger: browser.selection)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if (model.isPreparingToQueue || !model.queuedJobs.isEmpty)
                        && (!isSelecting || model.selectedItems.isEmpty)
                    {
                        IOSActiveQueueBanner(model: model)
                    }
                    IOSSelectionBar(
                        model: model, count: model.selectedItems.count, isSelecting: $isSelecting,
                        clear: { browser.selection = [] })
                }
            }
            .animation(Motion.animation(.smooth, reduceMotion: reduceMotion), value: isSelecting)
            .animation(Motion.animation(.smooth, reduceMotion: reduceMotion), value: model.isPreparingToQueue)
            .animation(Motion.animation(.smooth, reduceMotion: reduceMotion), value: model.queuedJobs.isEmpty)
            .onChange(of: isSelecting) { _, newValue in
                if model.isSelecting != newValue {
                    model.isSelecting = newValue
                }
            }
            .onChange(of: model.isSelecting) { _, active in
                if !active && isSelecting {
                    isSelecting = false
                }
            }
            .onChange(of: opened) { _, newValue in
                if newValue == nil, !isSelecting { browser.selection = [] }
            }
            .onDisappear { model.isSelecting = false }
            .navigationDestination(item: $opened) { id in
                IOSVideoDetailView(model: model, id: id)
                    .navigationTransition(.zoom(sourceID: id, in: zoom))
            }
        }

        @ViewBuilder
        private func content(browser: LibraryBrowser, sections: [MediaSection<VideoItem>]) -> some View {
            @Bindable var browser = browser
            Group {
                if sections.isEmpty {
                    Group {
                        if browser.quality.isActive && browser.search.isEmpty {
                            ContentUnavailableView {
                                Label("No Matching Videos", systemImage: "line.3.horizontal.decrease.circle")
                            } description: {
                                Text("No videos here match these filters.")
                            } actions: {
                                Button("Clear Filters") {
                                    StudioHaptics.selection()
                                    browser.quality = QualityFilter()
                                }
                            }
                        } else {
                            ContentUnavailableView.search(text: browser.search)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if showsListLayout {
                    filesList(browser: browser, sections: sections)
                } else {
                    filesGrid(browser: browser, sections: sections)
                }
            }
            .safeAreaBar(edge: .bottom) {
                if let error = model.library.persistenceError { IOSProblemNote(text: error) }
            }
        }

        private func filesGrid(browser: LibraryBrowser, sections: [MediaSection<VideoItem>]) -> some View {
            @Bindable var browser = browser
            return MediaGrid(
                sections: sections, selection: $browser.selection, name: \.name,
                actions: MediaGridActions(open: { opened = $0.first }, quickLook: model.toggleQuickLook),
                opensOnTap: !isSelecting
            ) {
                filesHeader(browser: browser)
            } tile: { item, state in
                LibraryTile(
                    item: item, state: state, thumbnails: model.thumbnailSource,
                    presetOverride: model.presetOverrides.shownOverride(
                        for: item.id, default: model.preset)?.displayName,
                    jobStatus: model.jobStatus(for: item)
                ).equatable()
                    .matchedTransitionSource(id: item.id, in: zoom)
                    .contextMenu {
                        IOSTileMenu(model: model, item: item)
                    } preview: {
                        LibraryTile(
                            item: item, state: MediaTileState(), thumbnails: model.thumbnailSource,
                            jobStatus: model.jobStatus(for: item)
                        )
                        .frame(width: 280, height: 190)
                    }
            }
        }

        private func filesList(browser: LibraryBrowser, sections: [MediaSection<VideoItem>]) -> some View {
            @Bindable var browser = browser
            return List {
                Section {
                    filesHeader(browser: browser)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            localFileRow(item, browser: browser)
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    if item.isAvailable, let url = item.fileURL {
                                        ShareLink(item: url) {
                                            Label("Share", systemImage: "square.and.arrow.up")
                                        }
                                        .tint(.blue)
                                        Button("Open", systemImage: "eye") {
                                            StudioHaptics.selection()
                                            model.quickLook(clicked: item)
                                        }
                                        .tint(.indigo)
                                        Button("Queue", systemImage: "plus.circle") {
                                            StudioHaptics.lightImpact()
                                            model.addToQueue(clicked: item)
                                        }
                                        .tint(.green)
                                        .disabled(!model.canAddToQueue(clicked: item))
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    Button("Remove", systemImage: "trash", role: .destructive) {
                                        StudioHaptics.selection()
                                        model.removeFromLibrary(clicked: item)
                                        toast?.show(
                                            "Removed from Files", systemImage: "minus.circle.fill", tint: .orange)
                                    }
                                }
                        }
                    } header: {
                        if !section.title.isEmpty {
                            HStack {
                                Text(section.title)
                                Spacer()
                                Text(section.subtitle)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }

        private func localFileRow(_ item: VideoItem, browser: LibraryBrowser) -> some View {
            let isSelected = browser.selection.contains(item.id)
            let url = item.fileURL ?? URL(filePath: "/\(item.name)")
            return Button {
                StudioHaptics.selection()
                if isSelecting {
                    if isSelected {
                        browser.selection.remove(item.id)
                    } else {
                        browser.selection.insert(item.id)
                    }
                } else {
                    browser.selection = [item.id]
                    opened = item.id
                }
            } label: {
                HStack(spacing: 12) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .accessibilityHidden(true)
                    }
                    JobThumbnail(
                        url: url,
                        thumbnails: model.thumbnailSource.cache,
                        thumbnailSource: model.thumbnailSource
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(ItemDescription.details(item))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let status = model.jobStatus(for: item) {
                        IOSItemJobStatusBadge(status: status, compact: true)
                    }
                    if !isSelecting {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, density.rowVerticalPadding / 2)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        private func filesHeader(browser: LibraryBrowser) -> some View {
            @Bindable var browser = browser
            return VStack(spacing: 0) {
                MediaKindPicker(selection: $browser.mediaFilter)
                    .padding(.horizontal)
                    .padding(.top, 8)
                SavingsHeader(
                    couldFree: model.couldFreeShown, totalBytes: browser.snapshot.totalBytes,
                    availableCount: browser.snapshot.items.count(where: \.isAvailable)
                ) {
                    Menu {
                        Picker("Resolution", selection: $model.advanced.resolution) {
                            ForEach(AdvancedOptions.Resolution.allCases, id: \.self) {
                                Text($0.title).tag($0)
                            }
                        }
                    } label: {
                        Label(model.advanced.resolution.title, systemImage: "slider.horizontal.3")
                    }
                }
            }
        }

        private var subtitle: String {
            guard !model.library.items.isEmpty else { return "" }
            let badge = model.badgeFilter
            let total = model.library.items.count { item in badge.map(item.badges.contains) ?? true }
            return model.subtitle(
                for: model.browser, total: total, selected: model.selectedItems,
                activity: model.library.isScanning ? "Scanning…" : nil)
        }
    }

    /// Adaptive toolbar for library grids: inline controls on regular width (iPad), compact menu on iPhone/folded Duo.
    struct IOSGridToolbar: ToolbarContent {
        @Bindable var browser: LibraryBrowser
        var shareURLs: [URL]?
        @Binding var isSelecting: Bool
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass

        var body: some ToolbarContent {
            ToolbarItem(placement: .primaryAction) {
                Button(isSelecting ? "Done" : "Select") {
                    StudioHaptics.selection()
                    isSelecting.toggle()
                    if !isSelecting { browser.selection = [] }
                }
                .accessibilityIdentifier("selectToggle")
            }
            if horizontalSizeClass == .compact {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if let shareURLs, !shareURLs.isEmpty {
                            ShareLink(items: shareURLs) {
                                Label("Share…", systemImage: "square.and.arrow.up")
                            }
                            Divider()
                        }
                        Picker("Group By", selection: $browser.grouping) {
                            Text("Years").tag(Grouping.year)
                            Text("Months").tag(Grouping.month)
                            Text("All").tag(Grouping.none)
                        }
                        Picker("Sort", selection: $browser.sort) {
                            Text("Biggest First").tag(Sort.biggestFirst)
                            Text("Newest First").tag(Sort.newestFirst)
                        }
                        Divider()
                        Button("Select All", systemImage: "checkmark.circle") {
                            StudioHaptics.selection()
                            browser.selection = Set(browser.snapshot.items.map(\.id))
                        }
                        if !browser.selection.isEmpty {
                            Button("Deselect All", systemImage: "xmark.circle") {
                                StudioHaptics.selection()
                                browser.selection = []
                            }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    LibraryFilterMenu(browser: browser)
                }
            } else {
                GridToolbar(browser: browser, shareURLs: shareURLs)
            }
        }
    }

    private struct IOSLocalFilesWelcome: View {
        let error: String?
        let addFiles: () -> Void
        @Environment(\.studioDensity) private var density

        var body: some View {
            ScrollView {
                VStack(spacing: density.sectionSpacing) {
                    StudioHeroDropCanvas(
                        title: "Add Media from Files",
                        subtitle:
                            "Pick videos, photos, or folders. Originals stay untouched, metadata stays intact, "
                            + "and copies save to \(DeviceCopy.filesAppLocation).",
                        systemImage: "photo.on.rectangle.angled",
                        tint: .blue,
                        badges: ["4K", "HEVC", "MOV", "MP4", "HEIC", "RAW"],
                        primaryButtonTitle: "Add Files…",
                        onPrimaryAction: addFiles
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Label("Nothing changes until you start a conversion.", systemImage: "checkmark.shield")
                        Label("Keeps capture date, location, and camera details.", systemImage: "tag")
                        Label("Saved to \(DeviceCopy.filesAppLocation).", systemImage: "folder")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius)

                    if let error {
                        IOSProblemNote(text: error)
                    }
                }
                .padding(density.cardPadding)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private struct IOSTileMenu: View {
        let model: ConvertModel
        let item: VideoItem
        @Environment(\.studioToast) private var toast

        var body: some View {
            Button("Add to Queue", systemImage: "plus") {
                StudioHaptics.lightImpact()
                model.addToQueue(clicked: item)
            }
            .disabled(!model.canAddToQueue(clicked: item))
            Divider()
            Button("Quick Look", systemImage: "eye") {
                StudioHaptics.selection()
                model.quickLook(clicked: item)
            }
            .disabled(!item.isAvailable)
            ShareLink(items: model.shareURLs(clicked: item)) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            .disabled(!item.isAvailable)
            Divider()
            Button("Remove from Library", systemImage: "minus.circle") {
                StudioHaptics.selection()
                model.removeFromLibrary(clicked: item)
                toast?.show("Removed from Files", systemImage: "minus.circle.fill", tint: .orange)
            }
        }
    }

    struct IOSProblemNote: View {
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
            .padding(.horizontal)
            .padding(.bottom, 4)
            .accessibilityElement(children: .combine)
        }
    }
#endif
