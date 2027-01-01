import AppCore
import SwiftUI
import UniformTypeIdentifiers

/// Visual Bento gallery for the Clean & Dedupe tool on Mac and iPhone.
public struct CleanerOverviewView: View {
    private let open: (CleanerAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?

    @Environment(\.studioDensity) private var density

    @State private var isDropTargeted = false
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    #if os(macOS)
        @State private var isShowingImporter = false
    #endif

    public init(open: @escaping (CleanerAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    private static let actionsByID: [String: CleanerAction] = Dictionary(
        uniqueKeysWithValues: CleanerAction.allCases.map { ($0.id, $0) }
    )

    private static let searchIndex: StudioCatalogSearchIndex = StudioCatalogSearchIndex(
        entries: CleanerAction.allCases.map { action in
            StudioCatalogEntry(
                id: action.id,
                title: action.title,
                subtitle: action.summary,
                keywords: Self.keywords(for: action),
                category: "Cleanup Tools"
            )
        }
    )

    private static func keywords(for action: CleanerAction) -> [String] {
        switch action {
        case .duplicates:
            [
                "duplicate", "copies", "exact", "similar", "burst", "bursts",
                "dedupe", "deduplicate", "sharpest", "clone", "redundant",
            ]
        case .clutter:
            [
                "storage", "space", "disk", "large", "biggest", "oversized",
                "breakdown", "treemap", "junk", "folders", "size", "usage",
            ]
        case .photosAudit:
            [
                "4k", "video", "live photo", "live photos", "raw", "dng",
                "icloud", "library", "bloat", "hevc", "heavy",
            ]
        case .photosDeepHygiene:
            [
                "blurry", "blur", "out of focus", "dark", "pocket", "screenshots",
                "screenshot", "bad", "fuzzy", "underexposed", "hygiene", "cleanup",
            ]
        case .folderDiff:
            [
                "diff", "compare", "sync", "missing", "changed", "identical",
                "backup", "mirror", "two folders", "delta",
            ]
        case .organizeFolder:
            [
                "sort", "tidy", "messy", "downloads", "desktop", "rules",
                "date", "type", "undo", "auto", "clean up", "file",
            ]
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 220), spacing: density.gridSpacing)]
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleActions: [CleanerAction] {
        let query = trimmedQuery
        if query.isEmpty {
            return CleanerAction.allCases
        }
        return Self.searchIndex.search(query).compactMap { Self.actionsByID[$0] }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                #if os(macOS)
                    if onDropFiles != nil {
                        StudioHeroDropCanvas(
                            title: "Drop Folders to Scan for Duplicates",
                            subtitle: "Finds exact copies and near-identical bursts; originals only go to Trash.",
                            systemImage: "folder.badge.minus",
                            tint: .pink,
                            badges: ["Duplicates", "Storage", "Photos", "Undo"],
                            primaryButtonTitle: "Choose Folders…",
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
                            title: trimmedQuery.isEmpty ? "Cleanup Tools" : "Best Matches",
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
            .navigationTitle("Clean & Dedupe")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropFiles, !urls.isEmpty else { return false }
            onDropFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        #if os(macOS)
            .studioFileImporter(
                isPresented: $isShowingImporter,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: true
            ) { result in
                guard case .success(let urls) = result, !urls.isEmpty else { return }
                onDropFiles?(urls)
            }
        #endif
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Filter cleanup tools…", text: $searchText)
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
            Text("No matching cleanup tools")
                .font(.headline)
            Text("Try another search term or show all cleanup tools.")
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
            Image(systemName: "trash.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(
                "All scanning runs offline. Nothing is deleted automatically — items move to Trash only "
                    + "after you confirm."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func actionTile(_ action: CleanerAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: CleanerTool().id, page: action.id)) {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cleaner.action.\(action.id)")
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
            .accessibilityIdentifier("cleaner.action.\(action.id)")
        #endif
    }
}

#if os(macOS)
    public struct CleanerMacPage: View {
        private let workspace: CleanerWorkspace
        private let page: String?
        private let open: (String) -> Void

        @Environment(\.studioDensity) private var density

        public init(workspace: CleanerWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        private static let subToolItems: [StudioSubToolItem] = CleanerAction.allCases.map {
            StudioSubToolItem(id: $0.id, title: $0.title, systemImage: $0.systemImage, tint: $0.color)
        }

        public var body: some View {
            if let page, let action = CleanerAction.from(page: page) {
                VStack(spacing: 0) {
                    StudioSubToolStrip(
                        suiteTitle: "Clean",
                        items: Self.subToolItems,
                        selectedID: action.id,
                        onSelect: { open($0 ?? "") }
                    )
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, density.rowVerticalPadding)
                    Divider()
                    CleanerActionView(workspace: workspace, action: action)
                }
            } else {
                CleanerOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        workspace.receive(urls: urls, action: .duplicates)
                        open(CleanerAction.duplicates.id)
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class CleanerIOSScene: IOSToolScene {
        private let workspace: CleanerWorkspace
        public init(workspace: CleanerWorkspace = CleanerWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { CleanerTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if let page, let action = CleanerAction.from(page: page) {
                CleanerActionView(workspace: workspace, action: action)
            } else {
                CleanerOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
        public func reset(page: String?) {
            workspace.reset(page: page)
        }
    }
#endif
