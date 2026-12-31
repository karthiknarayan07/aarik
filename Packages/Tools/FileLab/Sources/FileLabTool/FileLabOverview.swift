import AppCore
import SwiftUI
import UniformTypeIdentifiers

/// Visual Bento gallery for the File & Dev Lab suite on Mac and iPhone.
public struct FileLabOverviewView: View {
    private let open: (FileLabAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isDropTargeted = false
    @State private var searchQuery = ""
    @State private var selectedCategory: Category = .all
    @FocusState private var isSearchFocused: Bool

    #if os(macOS)
        @State private var isShowingImporter = false
    #endif

    public init(open: @escaping (FileLabAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    private enum Category: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case imageMediaStudio = "Image & Media Studio"
        case fileUtilities = "File Utilities"
        case developerUtilities = "Developer Utilities"

        var id: String { rawValue }

        var actions: [FileLabAction] {
            switch self {
            case .all:
                Self.groupedSections.flatMap(\.actions)
            case .imageMediaStudio:
                [
                    .imageStudio, .batchResize, .watermarkFrame, .colorPalette,
                    .photoCollage, .videoStoryboard, .videoCrop,
                ]
            case .fileUtilities:
                [.archive, .archivePeek, .qrStudio, .checksum]
            case .developerUtilities:
                [.devUtils]
            }
        }

        var footer: String {
            switch self {
            case .all:
                ""
            case .imageMediaStudio:
                "Remove backgrounds, batch resize, add camera EXIF frames & watermarks, extract palettes & icons, "
                    + "compose collages, build video storyboards, or crop & watermark videos offline."
            case .fileUtilities:
                "Create clean archives, peek inside ZIPs and extract files selectively, generate/scan QR codes, "
                    + "and verify streaming SHA-256/512 checksums offline."
            case .developerUtilities:
                "Format JSON, encode Base64 or URLs, inspect JWTs without signature verification, "
                    + "convert timestamps, and generate UUIDs offline."
            }
        }

        static let groupedSections: [Category] = [
            .imageMediaStudio,
            .fileUtilities,
            .developerUtilities,
        ]
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 220), spacing: density.gridSpacing)]
    }

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleSections: [(category: Category, actions: [FileLabAction])] {
        let query = trimmedQuery
        let matches: (FileLabAction) -> Bool = { action in
            guard !query.isEmpty else { return true }
            return action.title.localizedStandardContains(query)
                || action.summary.localizedStandardContains(query)
        }
        let categories = selectedCategory == .all ? Category.groupedSections : [selectedCategory]
        return categories.compactMap { category in
            let filtered = category.actions.filter(matches)
            return filtered.isEmpty ? nil : (category, filtered)
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                #if os(macOS)
                    if onDropFiles != nil {
                        StudioHeroDropCanvas(
                            title: "Drop Files or Folders to Start",
                            subtitle: "Drop a file to hash or archive, or drop an .aar vault to unlock it.",
                            systemImage: "archivebox.fill",
                            tint: .indigo,
                            badges: ["ZIP", "AAR", "MP4", "PNG", "JSON"],
                            primaryButtonTitle: "Choose Files…",
                            isTargeted: isDropTargeted,
                            onPrimaryAction: { isShowingImporter = true }
                        )
                    }
                #endif

                filterBar

                if visibleSections.isEmpty {
                    emptyFilterView
                } else {
                    ForEach(visibleSections, id: \.category.id) { section in
                        VStack(alignment: .leading, spacing: density.gridSpacing) {
                            sectionHeader(title: section.category.rawValue, count: section.actions.count)

                            LazyVGrid(columns: gridColumns, spacing: density.gridSpacing) {
                                ForEach(section.actions) { action in
                                    actionTile(action)
                                }
                            }

                            if section.category == .developerUtilities {
                                devUtilityBadges
                            }

                            Text(section.category.footer)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(density.cardPadding)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
            .navigationTitle("File & Dev Lab")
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
                allowedContentTypes: [.item, .folder],
                allowsMultipleSelection: true
            ) { result in
                guard case .success(let urls) = result, !urls.isEmpty else { return }
                onDropFiles?(urls)
            }
        #endif
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Filter File & Dev Lab tools…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .focused($isSearchFocused)
                    .onSubmit {}

                if !searchQuery.isEmpty {
                    Button {
                        StudioHaptics.selection()
                        searchQuery = ""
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

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Category.allCases) { category in
                        categoryPill(category)
                    }
                }
            }
        }
    }

    private var emptyFilterView: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No matching File & Dev Lab tools")
                .font(.headline)
            Text("Try another search term or switch back to All categories.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Show All Tools") {
                StudioHaptics.selection()
                searchQuery = ""
                selectedCategory = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
    }

    private func categoryPill(_ category: Category) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            StudioHaptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                selectedCategory = category
            }
        } label: {
            Text(category.rawValue)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, density.rowVerticalPadding)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.indigo.opacity(reduceTransparency ? 0.24 : 0.16))
                            .overlay {
                                Capsule().strokeBorder(Color.indigo.opacity(0.42), lineWidth: 1)
                            }
                    } else {
                        Capsule()
                            .fill(.quaternary.opacity(0.45))
                    }
                }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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

    private var devUtilityBadges: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(DevTextUtilityMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(FileLabAction.devUtils.color)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(FileLabAction.devUtils.color.opacity(0.12), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(FileLabAction.devUtils.color.opacity(0.24), lineWidth: 1)
                        }
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder private func actionTile(_ action: FileLabAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: FileLabTool().id, page: action.id)) {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("filelab.action.\(action.id)")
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
            .accessibilityIdentifier("filelab.action.\(action.id)")
        #endif
    }
}

#if os(macOS)
    public struct FileLabMacPage: View {
        private let workspace: FileLabWorkspace
        private let page: String?
        private let open: (String) -> Void

        @Environment(\.studioDensity) private var density

        public init(workspace: FileLabWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        private static let subToolItems: [StudioSubToolItem] = FileLabAction.allCases.map {
            StudioSubToolItem(id: $0.id, title: $0.title, systemImage: $0.systemImage, tint: $0.color)
        }

        public var body: some View {
            if let page, let action = FileLabAction(rawValue: page) {
                VStack(spacing: 0) {
                    StudioSubToolStrip(
                        suiteTitle: "File Lab",
                        items: Self.subToolItems,
                        selectedID: action.id,
                        onSelect: { open($0 ?? "") }
                    )
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, density.rowVerticalPadding)
                    Divider()
                    FileLabActionView(workspace: workspace, action: action)
                }
            } else {
                FileLabOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        workspace.receive(urls: urls, action: .archive)
                        open(FileLabAction.archive.id)
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class FileLabIOSScene: IOSToolScene {
        private let workspace: FileLabWorkspace
        public init(workspace: FileLabWorkspace = FileLabWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { FileLabTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if let page, let action = FileLabAction(rawValue: page) {
                FileLabActionView(workspace: workspace, action: action)
            } else {
                FileLabOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
    }
#endif
