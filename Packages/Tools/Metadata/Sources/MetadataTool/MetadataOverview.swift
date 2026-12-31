import AppCore
import SwiftUI
import UniformTypeIdentifiers

/// Visual Bento gallery of Privacy & Files actions for both Mac and iPhone.
public struct MetadataOverviewView: View {
    private let open: (MetadataAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?

    @Environment(\.studioDensity) private var density

    @State private var isDropTargeted = false

    #if os(macOS)
        @State private var isShowingImporter = false
    #endif

    public init(open: @escaping (MetadataAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 220), spacing: density.gridSpacing)]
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

                VStack(alignment: .leading, spacing: density.gridSpacing) {
                    sectionHeader(title: "Privacy & File Tools", count: MetadataAction.allCases.count)

                    LazyVGrid(columns: gridColumns, spacing: density.gridSpacing) {
                        ForEach(MetadataAction.allCases) { action in
                            actionTile(action)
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
    }
#endif
