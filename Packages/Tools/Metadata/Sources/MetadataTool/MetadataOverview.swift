import AppCore
import SwiftUI
import UniformTypeIdentifiers

/// Visual Bento gallery of Privacy & Files actions for both Mac and iPhone.
public struct MetadataOverviewView: View {
    private let open: (MetadataAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?

    @Environment(\.studioDensity) private var density

    @State private var isDropTargeted = false
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    #if os(macOS)
        @State private var isShowingImporter = false
    #endif

    public init(open: @escaping (MetadataAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    private static let actionsByID: [String: MetadataAction] = Dictionary(
        uniqueKeysWithValues: MetadataAction.allCases.map { ($0.id, $0) }
    )

    private static let searchIndex: StudioCatalogSearchIndex = StudioCatalogSearchIndex(
        entries: MetadataAction.allCases.map { action in
            StudioCatalogEntry(
                id: action.id,
                title: action.title,
                subtitle: action.summary,
                keywords: Self.keywords(for: action),
                category: "Privacy & File Tools"
            )
        }
    )

    private static func keywords(for action: MetadataAction) -> [String] {
        switch action {
        case .scrub:
            [
                "gps", "location", "coordinates", "exif", "iptc", "xmp", "strip",
                "remove", "privacy", "sanitize", "camera", "serial", "author", "anonymize",
            ]
        case .inspect:
            [
                "exif", "tags", "audit", "viewer", "diff", "side by side",
                "camera", "lens", "privacy", "check", "hidden", "properties",
            ]
        case .specMatrix:
            [
                "specs", "codec", "bitrate", "resolution", "fps", "hdr", "compare",
                "table", "csv", "markdown", "export", "mediainfo", "ffprobe", "technical",
            ]
        case .fixDates:
            [
                "timestamp", "timestamps", "timezone", "time zone", "clock", "shift",
                "date", "created", "modified", "exif date", "chronological", "sync",
            ]
        case .rename:
            [
                "bulk", "pattern", "template", "tokens", "counter", "sequence",
                "prefix", "suffix", "find", "replace", "undo", "filenames",
            ]
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 220), spacing: density.gridSpacing)]
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleActions: [MetadataAction] {
        let query = trimmedQuery
        if query.isEmpty {
            return MetadataAction.allCases
        }
        return Self.searchIndex.search(query).compactMap { Self.actionsByID[$0] }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                #if os(macOS)
                    if onDropFiles != nil {
                        StudioHeroDropCanvas(
                            title: "Drop Photos, Videos, or PDFs to Scrub",
                            subtitle: "Opens Clean Metadata with your files ready to create verified clean copies.",
                            systemImage: "shield.lefthalf.filled",
                            tint: .green,
                            badges: ["EXIF", "GPS", "PDF", "MP4"],
                            primaryButtonTitle: "Choose Files…",
                            isTargeted: isDropTargeted,
                            onPrimaryAction: { isShowingImporter = true }
                        )
                    }
                #endif

                filterBar

                let actions = visibleActions
                if actions.isEmpty {
                    emptyFilterView
                } else {
                    VStack(alignment: .leading, spacing: density.gridSpacing) {
                        sectionHeader(
                            title: trimmedQuery.isEmpty ? "Privacy & File Tools" : "Best Matches",
                            count: actions.count
                        )

                        LazyVGrid(columns: gridColumns, spacing: density.gridSpacing) {
                            ForEach(actions) { action in
                                actionTile(action)
                            }
                        }
                    }
                }

                safetyFooter
            }
            .padding(density.cardPadding)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
            .navigationTitle("Privacy & Files")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropFiles else { return false }
            let supported = urls.filter(MetadataWorkspace.isSupported)
            guard !supported.isEmpty else { return false }
            onDropFiles(supported)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isShowingImporter,
                allowedContentTypes: MetadataAction.allowedContentTypes,
                allowsMultipleSelection: true
            ) { result in
                guard case .success(let urls) = result else { return }
                let supported = urls.filter(MetadataWorkspace.isSupported)
                guard !supported.isEmpty else { return }
                onDropFiles?(supported)
            }
        #endif
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter privacy & file tools…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .focused($isSearchFocused)
                .onSubmit {}
                .onKeyPress(.escape) {
                    guard !searchText.isEmpty || isSearchFocused else { return .ignored }
                    if !searchText.isEmpty {
                        StudioHaptics.selection()
                        searchText = ""
                    } else {
                        isSearchFocused = false
                    }
                    return .handled
                }

            if !searchText.isEmpty {
                Button {
                    StudioHaptics.selection()
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, density.rowVerticalPadding + 2)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        #if os(macOS)
            .background {
                Button("") {
                    isSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
            }
        #endif
    }

    private var emptyFilterView: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No matching privacy & file tools")
                .font(.headline)
            Text("Try another search term or show all privacy & file tools.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Show All Tools") {
                StudioHaptics.selection()
                searchText = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text("\(count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.6), in: Capsule())
        }
    }

    private var safetyFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Everything stays on this device. Metadata cleaning always creates verified new copies.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func actionTile(_ action: MetadataAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: MetadataTool().id, page: action.id)) {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("metadata.action.\(action.id)")
        #else
            Button {
                StudioHaptics.selection()
                open(action)
            } label: {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("metadata.action.\(action.id)")
        #endif
    }
}

#if os(macOS)
    public struct MetadataMacPage: View {
        private let workspace: MetadataWorkspace
        private let page: String?
        private let open: (String) -> Void

        @Environment(\.studioDensity) private var density

        public init(workspace: MetadataWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        private static let subToolItems: [StudioSubToolItem] = MetadataAction.allCases.map {
            StudioSubToolItem(id: $0.id, title: $0.title, systemImage: $0.systemImage, tint: $0.color)
        }

        public var body: some View {
            if let page, let action = MetadataAction(rawValue: page) {
                VStack(spacing: 0) {
                    StudioSubToolStrip(
                        suiteTitle: "Privacy",
                        items: Self.subToolItems,
                        selectedID: action.id,
                        onSelect: { open($0 ?? "") }
                    )
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, density.rowVerticalPadding)
                    Divider()
                    MetadataActionView(workspace: workspace, action: action, onOpenAction: { open($0.id) })
                }
            } else {
                MetadataOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        workspace.receive(urls: urls, action: .scrub)
                        open(MetadataAction.scrub.id)
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class MetadataIOSScene: IOSToolScene {
        private let workspace: MetadataWorkspace
        public init(workspace: MetadataWorkspace = MetadataWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { MetadataTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if let page, let action = MetadataAction(rawValue: page) {
                MetadataActionView(workspace: workspace, action: action)
            } else {
                MetadataOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
        public func reset(page: String?) {
            workspace.reset(page: page)
        }
    }
#endif
