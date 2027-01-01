#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import LocalLibrary
    import Photos
    import PhotosLibrary
    import PhotosUI
    import QuickLook
    import SwiftUI
    import UIKit

    /// Presents PhotoKit's limited library picker from the active key window's top view controller.
    @MainActor
    private enum LimitedLibraryPicker {
        static func present() {
            let scene =
                UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            guard var controller = scene?.keyWindow?.rootViewController else { return }
            while let presented = controller.presentedViewController {
                controller = presented
            }
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
        }
    }

    /// iOS Photos browser: reads metadata without downloading originals, handles limited and denied access states
    /// natively, and presents the Photos grid with Apple Intelligence search tokens.
    struct IOSPhotosView: View {
        @Bindable var model: ConvertModel

        var body: some View {
            let photos = model.photos
            Group {
                if !photos.isAuthorizationKnown {
                    ProgressView()
                } else {
                    switch photos.authorization {
                    case .notDetermined:
                        IOSPhotosAccessPrompt { Task { await photos.requestAccess() } }
                    case .denied, .restricted:
                        IOSPhotosAccessDenied(
                            isRestricted: photos.authorization == .restricted,
                            openSettings: model.openPhotosAccessSettings)
                    case .limited, .authorized:
                        IOSPhotosGridView(model: model)
                    }
                }
            }
            .navigationTitle(IOSPage.photos.title)
            .task { await photos.start() }
        }
    }

    private struct IOSPhotosAccessPrompt: View {
        let allow: () -> Void
        @Environment(\.studioDensity) private var density

        var body: some View {
            ScrollView {
                StudioHeroDropCanvas(
                    title: "See Your Photos Videos",
                    subtitle:
                        "\(AppInfo.displayName) lists your videos without downloading them and changes nothing in "
                        + "Photos until you convert a video.",
                    systemImage: "photo.on.rectangle",
                    tint: .pink,
                    badges: ["Read-Only", "No Downloads", "HDR & 4K"],
                    primaryButtonTitle: "Allow Access to Photos…",
                    onPrimaryAction: allow
                )
                .padding(density.cardPadding)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private struct IOSPhotosAccessDenied: View {
        let isRestricted: Bool
        let openSettings: () -> Void
        @Environment(\.studioDensity) private var density

        var body: some View {
            ScrollView {
                VStack(spacing: density.sectionSpacing) {
                    ContentUnavailableView {
                        Label("Photos Access Is Off", systemImage: "lock")
                    } description: {
                        Text(
                            isRestricted
                                ? "Access to Photos is restricted on \(DeviceCopy.thisDevice), "
                                    + "so its videos can't be shown."
                                : "Allow access to Photos in Settings to see your videos here.")
                    } actions: {
                        if !isRestricted {
                            Button("Open Settings…") {
                                StudioHaptics.selection()
                                openSettings()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                }
                .padding(density.cardPadding)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private struct IOSPhotosAccessLimited: View {
        let openSettings: () -> Void
        @Environment(\.studioDensity) private var density

        var body: some View {
            ScrollView {
                StudioHeroDropCanvas(
                    title: "No Videos Are Shared",
                    subtitle:
                        "You gave \(AppInfo.displayName) access to some of your photos only, and none of them is a "
                        + "video. Choose more videos to see them here.",
                    systemImage: "photo.badge.exclamationmark",
                    tint: .pink,
                    badges: ["Limited Access"],
                    primaryButtonTitle: "Choose More Videos…",
                    secondaryButtonTitle: "Open Settings…",
                    onPrimaryAction: { LimitedLibraryPicker.present() },
                    onSecondaryAction: openSettings
                )
                .padding(density.cardPadding)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private struct IOSPhotosGridView: View {
        @Bindable var model: ConvertModel
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var opened: UUID?
        @State private var isSelecting = false
        @Namespace private var zoom

        var body: some View {
            @Bindable var browser = model.photosBrowser
            let photos = model.photos
            Group {
                if photos.items.isEmpty {
                    if photos.hasLoaded, photos.loadError == nil, photos.authorization == .limited {
                        IOSPhotosAccessLimited(openSettings: model.openPhotosAccessSettings)
                    } else {
                        IOSPhotosEmpty(isLoading: !photos.hasLoaded, error: photos.loadError) {
                            Task { await photos.start() }
                        }
                    }
                } else {
                    grid(browser)
                        .safeAreaBar(edge: .bottom) {
                            if let error = photos.loadError { IOSProblemNote(text: error) }
                        }
                }
            }
            .navigationSubtitle(subtitle)
            .toolbar { IOSGridToolbar(browser: browser, shareURLs: nil, isSelecting: $isSelecting) }
            .sensoryFeedback(.selection, trigger: browser.selection)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if (model.isPreparingToQueue || !model.queuedJobs.isEmpty)
                        && (!isSelecting || model.selectedPhotoItems.isEmpty)
                    {
                        IOSActiveQueueBanner(model: model)
                    }
                    IOSSelectionBar(
                        model: model, count: model.selectedPhotoItems.count, isSelecting: $isSelecting,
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
            .assistantSearchable(
                search: model.assistant.photosSearch, browser: browser, sidebarBadge: nil, shrunkIDs: nil
            )
            .quickLookPreview($model.quickLookURL)
        }

        @ViewBuilder private func grid(_ browser: LibraryBrowser) -> some View {
            @Bindable var browser = browser
            let sections = model.photoSections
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
            } else {
                MediaGrid(
                    sections: sections, selection: $browser.selection, name: \.name,
                    actions: MediaGridActions(open: { opened = $0.first }, quickLook: model.quickLookPhotoPoster),
                    opensOnTap: !isSelecting
                ) {
                    VStack(spacing: 0) {
                        MediaKindPicker(selection: $browser.mediaFilter)
                            .padding(.horizontal)
                            .padding(.top, 8)
                        IOSPhotosHeader(
                            totalBytes: browser.snapshot.totalBytes,
                            mediaFilter: browser.mediaFilter)
                        if model.photos.authorization == .limited {
                            IOSLimitedPhotosNote(openSettings: model.openPhotosAccessSettings)
                        }
                    }
                } tile: { item, state in
                    LibraryTile(
                        item: item, state: state, thumbnails: model.thumbnailSource,
                        jobStatus: model.jobStatus(for: item)
                    )
                    .equatable()
                    .matchedTransitionSource(id: item.id, in: zoom)
                    .contextMenu {
                        Button("Add to Queue", systemImage: "plus") {
                            StudioHaptics.lightImpact()
                            model.addPhotosToQueue(clicked: item)
                        }
                        Divider()
                        Button("Show in Photos", systemImage: "photo.on.rectangle") {
                            StudioHaptics.selection()
                            model.showInPhotos(item)
                        }
                        Button("Quick Look", systemImage: "eye") {
                            StudioHaptics.selection()
                            model.quickLookPhotoPoster(of: item)
                        }
                    } preview: {
                        LibraryTile(
                            item: item, state: MediaTileState(), thumbnails: model.thumbnailSource,
                            jobStatus: model.jobStatus(for: item)
                        )
                        .frame(width: 280, height: 190)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Videos in Photos")
            }
        }

        private var subtitle: String {
            guard !model.photos.items.isEmpty else { return "" }
            return model.subtitle(
                for: model.photosBrowser, total: model.photos.items.count, selected: model.selectedPhotoItems,
                activity: model.photos.isScanning ? "Reading…" : nil)
        }
    }

    private struct IOSPhotosEmpty: View {
        let isLoading: Bool
        let error: String?
        let retry: () -> Void

        var body: some View {
            if let error {
                ContentUnavailableView {
                    Label("Couldn't Read Photos", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        StudioHaptics.selection()
                        retry()
                    }
                }
            } else if isLoading {
                ProgressView("Reading your Photos videos…")
            } else {
                EmptyState(
                    "No Videos in Photos", systemImage: "photo.on.rectangle",
                    message: "Videos you record or import show up here.")
            }
        }
    }

    private struct IOSPhotosHeader: View {
        let totalBytes: Int64
        var mediaFilter: MediaKindFilter = .all
        @Environment(\.studioDensity) private var density

        private var heading: String {
            guard totalBytes > 0 else {
                return switch mediaFilter {
                case .all: "Your Photos library"
                case .videos: "Your Photos videos"
                case .images: "Your Photos images"
                }
            }
            let suffix =
                switch mediaFilter {
                case .all: "total"
                case .videos: "in videos"
                case .images: "in images"
                }
            return "\(ByteFormat.string(totalBytes)) \(suffix)"
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(heading)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                Text("Nothing in Photos changes until you convert it")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .pink)
            .padding(.horizontal)
            .padding(.vertical, density.rowVerticalPadding)
            .accessibilityElement(children: .combine)
        }
    }

    private struct IOSLimitedPhotosNote: View {
        let openSettings: () -> Void
        @Environment(\.studioDensity) private var density

        var body: some View {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Limited access: only selected photos are shown.")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("Choose More…") {
                    StudioHaptics.selection()
                    LimitedLibraryPicker.present()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Settings…") {
                    StudioHaptics.selection()
                    openSettings()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
            .font(.caption)
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .padding(.horizontal)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
        }
    }
#endif
