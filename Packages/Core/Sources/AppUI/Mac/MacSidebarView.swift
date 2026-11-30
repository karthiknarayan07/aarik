#if os(macOS)
    import AppCore
    import SwiftUI

    /// The sidebar, as in Mail and Xcode: the shell's Home and Ask, then a Tools section with the hosted tool's pages
    /// nested under its own disclosure row. The tool lists only its pages, through `ToolSidebarModel`.
    public struct MacSidebarView<Module: MacToolScene>: View {
        let module: Module
        /// Whether Ask is listed: only while the on-device model can be asked.
        let showsAsk: Bool
        @Binding var showsExtraTool: Bool
        let extraTool: (any Tool)?
        let extraToolPages: [ExtraToolPage]
        @Binding var extraToolPage: String?
        @AppStorage private var isToolExpanded: Bool
        @AppStorage private var isExtraToolExpanded: Bool

        public init(
            module: Module, showsAsk: Bool, showsExtraTool: Binding<Bool> = .constant(false),
            extraTool: (any Tool)? = nil, extraToolPages: [ExtraToolPage] = [],
            extraToolPage: Binding<String?> = .constant(nil)
        ) {
            self.module = module
            self.showsAsk = showsAsk
            self._showsExtraTool = showsExtraTool
            self.extraTool = extraTool
            self.extraToolPages = extraToolPages
            self._extraToolPage = extraToolPage
            self._isExtraToolExpanded = AppStorage(
                wrappedValue: true, "sidebar.tool.\(extraTool?.id ?? "extra").expanded")
            self._isToolExpanded = AppStorage(wrappedValue: true, "sidebar.tool.\(module.tool.id).expanded")
        }

        public var body: some View {
            let sidebar = MacSidebarModel(showsAsk: showsAsk, tool: module.sidebar)
            let selection = Binding<MacSidebarSelection<Module.Destination>?> {
                if showsExtraTool, let extraTool {
                    return extraToolPage.map { .toolPage(tool: extraTool.id, page: $0) } ?? .tool(extraTool.id)
                }
                return module.selection.map(MacSidebarSelection.page)
            } set: { newValue in
                guard let newValue,
                    sidebar.accepts(
                        newValue, additionalToolID: extraTool?.id, additionalToolPages: extraToolPages.map(\.id))
                else { return }
                switch newValue {
                case .page(let page):
                    module.selection = page
                    showsExtraTool = false
                case .tool:
                    module.selection = nil
                    showsExtraTool = true
                    extraToolPage = nil
                case .toolPage(_, let page):
                    module.selection = nil
                    showsExtraTool = true
                    extraToolPage = page
                }
            }
            List(selection: selection) {
                SidebarRowLabel(title: "Home", systemImage: "house", tint: .blue)
                    .tag(MacSidebarSelection<Module.Destination>.page(.home))
                if showsAsk {
                    SidebarRowLabel(title: "Ask", systemImage: "sparkles", tint: .purple)
                        .tag(MacSidebarSelection<Module.Destination>.page(.ask))
                }
                Section("Tools") {
                    DisclosureGroup(isExpanded: $isToolExpanded) {
                        ForEach(sidebar.toolRows) { row in
                            SidebarRow(module: module, row: row)
                        }
                    } label: {
                        SidebarRowLabel(
                            title: module.tool.title, systemImage: module.tool.systemImage, tint: module.sidebarTint)
                    }
                    if let extraTool, extraToolPages.isEmpty {
                        SidebarRowLabel(title: extraTool.title, systemImage: extraTool.systemImage, tint: .orange)
                            .tag(MacSidebarSelection<Module.Destination>.tool(extraTool.id))
                    } else if let extraTool {
                        DisclosureGroup(isExpanded: $isExtraToolExpanded) {
                            ForEach(extraToolPages) { page in
                                SidebarRowLabel(title: page.title, systemImage: page.systemImage, tint: page.tint)
                                    .tag(
                                        MacSidebarSelection<Module.Destination>.toolPage(
                                            tool: extraTool.id, page: page.id))
                            }
                        } label: {
                            SidebarRowLabel(title: extraTool.title, systemImage: extraTool.systemImage, tint: .orange)
                                .tag(MacSidebarSelection<Module.Destination>.tool(extraTool.id))
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        }
    }

    private struct SidebarRow<Module: MacToolScene>: View {
        let module: Module
        let row: ToolSidebarModel<Module.Destination>.Row
        var body: some View {
            if let destination = row.item.destination {
                available(destination)
            }
        }

        private func available(_ destination: Module.Destination) -> some View {
            let item = row.item
            return HStack {
                SidebarRowLabel(
                    title: item.title, systemImage: item.systemImage, tint: item.tint, bounceValue: item.count)
                if let progress = item.progress {
                    Spacer()
                    ProgressView(value: progress)
                        .progressViewStyle(.circular)
                        .controlSize(.mini)
                }
            }
            .badge(item.count ?? 0)
            .tag(MacSidebarSelection<Module.Destination>.page(.page(destination)))
            // The row reads as its title; the count and the running progress are its value.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.accessibilityLabel)
            .accessibilityValue(item.accessibilityValue)
            .modifier(RowContextMenu(module: module, destination: destination))
            .modifier(RowFileDrop(module: module, destination: destination))
        }
    }

    /// The module's context menu for a row, only on the rows that have one.
    private struct RowContextMenu<Module: MacToolScene>: ViewModifier {
        let module: Module
        let destination: Module.Destination

        func body(content: Content) -> some View {
            if module.hasContextMenu(for: destination) {
                content.contextMenu { module.contextMenu(for: destination) }
            } else {
                content
            }
        }
    }

    /// Files dropped on a row, only on the rows that take them.
    private struct RowFileDrop<Module: MacToolScene>: ViewModifier {
        let module: Module
        let destination: Module.Destination

        func body(content: Content) -> some View {
            if module.acceptsFileDrop(on: destination) {
                content.dropDestination(for: URL.self) { urls, _ in
                    let urls = ImportDropGuard.importable(urls, isInternalDragActive: InternalDrag.isActive)
                    return !urls.isEmpty && module.dropFiles(urls, on: destination)
                }
            } else {
                content
            }
        }
    }

    extension SidebarTint {
        /// The system colour for the name, so the symbol follows the appearance and accessibility settings.
        public var color: Color {
            switch self {
            case .blue: .blue
            case .green: .green
            case .orange: .orange
            case .red: .red
            case .purple: .purple
            case .pink: .pink
            case .teal: .teal
            case .indigo: .indigo
            case .yellow: .yellow
            case .gray: .gray
            }
        }
    }

    /// A sidebar row's title with its symbol in the page's colour, hierarchical so it keeps its depth, as in Finder and Mail.
    public struct SidebarRowLabel: View {
        let title: String
        let systemImage: String
        let tint: SidebarTint?
        /// The symbol bounces once whenever this changes (a row's count): a finished video.
        let bounceValue: Int?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        public init(title: String, systemImage: String, tint: SidebarTint?, bounceValue: Int? = nil) {
            self.title = title
            self.systemImage = systemImage
            self.tint = tint
            self.bounceValue = bounceValue
        }

        public var body: some View {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint?.color ?? Color.secondary)
                    .symbolEffect(
                        .bounce, options: .nonRepeating,
                        value: Motion.bounceTrigger(bounceValue, reduceMotion: reduceMotion))
            }
        }
    }
#endif
