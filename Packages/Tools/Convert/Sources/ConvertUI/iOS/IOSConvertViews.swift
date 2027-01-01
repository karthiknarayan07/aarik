#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import struct LocalLibrary.LibraryItem
    import SwiftUI

    /// What the Tools tab pushes for Convert: its home (the list of pages) or one page.
    struct IOSConvertDestination: View {
        let scene: ConvertIOSScene
        let model: ConvertModel
        let page: String?

        var body: some View {
            if let page, let video = IOSVideoRoute(page) {
                IOSVideoRouteView(model: model, route: video)
            } else if let page, let iosPage = IOSPage(rawValue: page) {
                content(for: iosPage)
                    // The model queues and filters by the page it is on, so it follows what the stack shows.
                    .onAppear { model.selection = iosPage.videoPage }
            } else {
                IOSConvertHome(scene: scene, model: model)
            }
        }

        @ViewBuilder private func content(for page: IOSPage) -> some View {
            switch page {
            case .photos: IOSPhotosView(model: model)
            case .files: IOSLocalFilesView(model: model)
            case .queue: IOSQueueView(model: model)
            case .completed: IOSCompletedView(model: model)
            case .overview: IOSOverviewView(model: model)
            }
        }
    }

    /// A video's own page, reached from Search: which library it is in and which video.
    struct IOSVideoRoute {
        let id: UUID
        let isPhoto: Bool

        static func page(id: UUID, isPhoto: Bool) -> String { "\(isPhoto ? "photo" : "file")/\(id.uuidString)" }

        init?(_ page: String) {
            let parts = page.split(separator: "/")
            guard parts.count == 2, ["photo", "file"].contains(String(parts[0])),
                let id = UUID(uuidString: String(parts[1]))
            else { return nil }
            self.id = id
            isPhoto = parts[0] == "photo"
        }
    }

    private struct IOSVideoRouteView: View {
        @Bindable var model: ConvertModel
        let route: IOSVideoRoute

        var body: some View {
            IOSVideoDetailView(model: model, id: route.id)
                .onAppear {
                    // "Add to Queue" acts on the selection of the library the video is in.
                    model.selection = route.isPhoto ? .photosVideos : .localFiles
                    (route.isPhoto ? model.photosBrowser : model.browser).selection = [route.id]
                }
        }
    }

    /// Convert's home: the pages in a grouped list, with counts as badges and the running queue's progress on its row.
    struct IOSConvertHome: View {
        @Bindable var scene: ConvertIOSScene
        @Bindable var model: ConvertModel
        @Environment(\.studioDensity) private var density

        var body: some View {
            List {
                if model.isPreparingToQueue || !model.queuedJobs.isEmpty {
                    Section {
                        IOSActiveQueueBanner(model: model, showsOuterPadding: false)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }
                Section("Library") {
                    IOSPageRow(page: .photos, model: model)
                    IOSPageRow(page: .files, model: model)
                }
                Section("Activity") {
                    IOSPageRow(page: .queue, model: model)
                    IOSPageRow(page: .completed, model: model)
                }
            }
            .listStyle(.insetGrouped)
            .listRowSpacing(density == .compact ? 2 : 4)
            .navigationTitle(scene.tool.title)
            .onAppear { model.selection = .overview }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        StudioHaptics.selection()
                        scene.isSettingsPresented = true
                    } label: {
                        Label("Settings…", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("settings")
                }
            }
        }
    }

    private struct IOSPageRow: View {
        let page: IOSPage
        let model: ConvertModel
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.studioToast) private var toast

        private var count: Int? {
            switch page {
            case .overview: nil
            case .photos: model.photos.hasLoaded ? model.photos.items.count : nil
            case .files: model.library.items.count
            case .queue: model.activity.queue
            case .completed: model.activity.completed + model.activity.keptAsIs + model.activity.failed
            }
        }

        private var progress: Double? { page == .queue ? model.activity.runningProgress : nil }

        var body: some View {
            NavigationLink(value: model.route(to: page)) {
                HStack {
                    Label {
                        Text(page.title)
                    } icon: {
                        Image(systemName: page.systemImage)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(page.tint)
                            .symbolEffect(
                                .bounce,
                                value: Motion.bounceTrigger(
                                    page == .completed ? model.activity.completed : 0, reduceMotion: reduceMotion))
                    }
                    if progress != nil || (count ?? 0) > 0 {
                        Spacer()
                        HStack(spacing: 8) {
                            if let progress {
                                ProgressView(value: progress)
                                    .progressViewStyle(.circular)
                                    .controlSize(.mini)
                                    .accessibilityHidden(true)
                            }
                            if let count, count > 0 {
                                Text(count, format: .number)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            .accessibilityIdentifier("page.\(page.rawValue)")
            .accessibilityLabel(page.title)
            .accessibilityValue(value)
            .contextMenu { menu }
        }

        private var value: String {
            guard let count else { return "" }
            var parts = [count == 1 ? "1 item" : "\(count) items"]
            if page == .queue, let progress { parts.append("\(Int((progress * 100).rounded())) percent done") }
            if page == .completed, model.activity.failed > 0 { parts.append("\(model.activity.failed) failed") }
            return parts.joined(separator: ", ")
        }

        @ViewBuilder private var menu: some View {
            switch page {
            case .files:
                Button("Add Files…", systemImage: "plus") {
                    StudioHaptics.selection()
                    model.perform(.addVideos)
                }
            case .queue:
                Button(
                    model.isQueuePaused ? (model.waitsForStart ? "Start Queue" : "Resume Queue") : "Pause Queue",
                    systemImage: model.isQueuePaused ? "play.fill" : "pause.fill"
                ) {
                    let wasPaused = model.isQueuePaused
                    StudioHaptics.lightImpact()
                    model.perform(.pauseOrResumeQueue)
                    toast?.show(
                        wasPaused ? "Queue Running" : "Queue Paused",
                        systemImage: wasPaused ? "play.circle.fill" : "pause.circle.fill",
                        tint: .orange
                    )
                }
            case .completed:
                Button("Retry All Failed", systemImage: "arrow.clockwise") {
                    StudioHaptics.lightImpact()
                    model.perform(.retryAllFailed)
                    toast?.show("Retrying Failed Items", systemImage: "arrow.clockwise", tint: .blue)
                }
                .disabled(model.activity.failed == 0)
            default:
                EmptyView()
            }
        }
    }

    /// Search across the videos in Photos and in Files by name; a result opens the video's page.
    struct IOSSearchResults: View {
        let model: ConvertModel
        let query: String
        @Environment(\.studioToast) private var toast

        private func matches(_ items: [LibraryItem]) -> [LibraryItem] {
            guard !query.isEmpty else { return [] }
            return items.filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(100).map { $0 }
        }

        var body: some View {
            let photos = matches(model.photos.items)
            let files = matches(model.library.items)
            Group {
                if query.isEmpty {
                    ContentUnavailableView(
                        "Search Your Videos", systemImage: "magnifyingglass",
                        description: Text("Find a video by name in Photos or Files."))
                } else if photos.isEmpty && files.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List {
                        if !photos.isEmpty {
                            Section("Photos") {
                                ForEach(photos) { row($0, isPhoto: true) }
                            }
                        }
                        if !files.isEmpty {
                            Section("Files") {
                                ForEach(files) { row($0, isPhoto: false) }
                            }
                        }
                    }
                }
            }
            .task { await model.photos.start() }
        }

        private func row(_ item: LibraryItem, isPhoto: Bool) -> some View {
            NavigationLink(
                value: ToolRoute(toolID: model.tool.id, page: IOSVideoRoute.page(id: item.id, isPhoto: isPhoto))
            ) {
                HStack(spacing: 8) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let status = model.jobStatus(for: item) {
                        IOSItemJobStatusBadge(status: status, compact: true)
                    }
                    Text(ByteFormat.string(item.byteSize))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if isPhoto {
                    Button("Queue", systemImage: "plus.circle") {
                        StudioHaptics.lightImpact()
                        model.addPhotosToQueue(clicked: item)
                    }
                    .tint(.green)
                } else if item.isAvailable, let fileURL = item.fileURL {
                    ShareLink(item: fileURL) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .tint(.blue)
                    Button("Queue", systemImage: "plus.circle") {
                        StudioHaptics.lightImpact()
                        model.addToQueue(clicked: item)
                    }
                    .tint(.green)
                    .disabled(!model.canAddToQueue(clicked: item))
                }
            }
            .swipeActions(edge: .trailing) {
                if !isPhoto {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        StudioHaptics.selection()
                        model.removeFromLibrary(clicked: item)
                        toast?.show("Removed from Files", systemImage: "minus.circle.fill", tint: .orange)
                    }
                }
            }
        }
    }
#endif
