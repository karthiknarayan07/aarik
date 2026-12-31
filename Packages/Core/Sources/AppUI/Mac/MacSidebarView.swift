#if os(macOS)
    import AppCore
    import SwiftUI

    public struct MacExtraTool {
        public let tool: any Tool
        public let tint: SidebarTint
        public let pages: [ExtraToolPage]
        public let view: (String?, @escaping (String) -> Void) -> AnyView

        public init(
            tool: any Tool, tint: SidebarTint = .orange, pages: [ExtraToolPage] = [],
            view: @escaping (String?, @escaping (String) -> Void) -> AnyView
        ) {
            self.tool = tool
            self.tint = tint
            self.pages = pages
            self.view = view
        }

        var descriptor: MacExtraToolDescriptor {
            MacExtraToolDescriptor(id: tool.id, pageIDs: pages.map(\.id))
        }
    }

    /// The sidebar, as in Mail and Xcode: the shell's Home and Ask, then a Tools section with the primary tool's pages
    /// and each additional suite (defaulting to single top-level suite rows unless sub-tools are enabled in View).
    public struct MacSidebarView<Module: MacToolScene>: View {
        let module: Module
        /// Whether Ask is listed: only while the on-device model can be asked.
        let showsAsk: Bool
        @Binding var activeExtraToolID: String?
        @Binding var extraToolPage: String?
        let extraTools: [MacExtraTool]
        @AppStorage private var isToolExpanded: Bool
        @AppStorage("sidebar.showSubTools") private var showSubTools = false

        public init(
            module: Module, showsAsk: Bool, activeExtraToolID: Binding<String?> = .constant(nil),
            extraToolPage: Binding<String?> = .constant(nil), extraTools: [MacExtraTool] = []
        ) {
            self.module = module
            self.showsAsk = showsAsk
            self._activeExtraToolID = activeExtraToolID
            self._extraToolPage = extraToolPage
            self.extraTools = extraTools
            self._isToolExpanded = AppStorage(wrappedValue: true, "sidebar.tool.\(module.tool.id).expanded")
        }

        public init(
            module: Module, showsAsk: Bool, showsExtraTool: Binding<Bool> = .constant(false),
            extraTool: (any Tool)? = nil, extraToolPages: [ExtraToolPage] = [],
            extraToolPage: Binding<String?> = .constant(nil)
        ) {
            let activeID = Binding<String?> {
                showsExtraTool.wrappedValue ? extraTool?.id : nil
            } set: { newID in
                showsExtraTool.wrappedValue = newID != nil
            }
            let tools: [MacExtraTool] =
                extraTool.map {
                    [MacExtraTool(tool: $0, tint: .orange, pages: extraToolPages) { _, _ in AnyView(EmptyView()) }]
                } ?? []
            self.init(
                module: module, showsAsk: showsAsk, activeExtraToolID: activeID, extraToolPage: extraToolPage,
                extraTools: tools)
        }

        public var body: some View {
            let sidebar = MacSidebarModel(showsAsk: showsAsk, tool: module.sidebar)
            let selection = Binding<MacSidebarSelection<Module.Destination>?> {
                if let activeID = activeExtraToolID, extraTools.contains(where: { $0.tool.id == activeID }) {
                    if showSubTools, let page = extraToolPage {
                        return .toolPage(tool: activeID, page: page)
                    }
                    return .tool(activeID)
                }
                return module.selection.map(MacSidebarSelection.page)
            } set: { newValue in
                guard let newValue,
                    sidebar.accepts(newValue, additionalTools: extraTools.map(\.descriptor))
                else { return }
                switch newValue {
                case .page(let page):
                    module.selection = page
                    activeExtraToolID = nil
                case .tool(let id):
                    module.selection = nil
                    activeExtraToolID = id
                    extraToolPage = nil
                case .toolPage(let id, let page):
                    module.selection = nil
                    activeExtraToolID = id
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
                    ForEach(extraTools, id: \.tool.id) { entry in
                        if showSubTools {
                            ExtraToolSidebarGroup<Module.Destination>(entry: entry)
                        } else {
                            SidebarRowLabel(
                                title: entry.tool.title, systemImage: entry.tool.systemImage, tint: entry.tint
                            )
                            .tag(MacSidebarSelection<Module.Destination>.tool(entry.tool.id))
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        }
    }

    private struct ExtraToolSidebarGroup<Destination: Hashable & Sendable>: View {
        let entry: MacExtraTool
        @AppStorage private var isExpanded: Bool

        init(entry: MacExtraTool) {
            self.entry = entry
            self._isExpanded = AppStorage(wrappedValue: false, "sidebar.tool.\(entry.tool.id).expanded")
        }

        var body: some View {
            if entry.pages.isEmpty {
                SidebarRowLabel(title: entry.tool.title, systemImage: entry.tool.systemImage, tint: entry.tint)
                    .tag(MacSidebarSelection<Destination>.tool(entry.tool.id))
            } else {
                DisclosureGroup(isExpanded: $isExpanded) {
                    ForEach(entry.pages) { page in
                        SidebarRowLabel(title: page.title, systemImage: page.systemImage, tint: page.tint)
                            .tag(MacSidebarSelection<Destination>.toolPage(tool: entry.tool.id, page: page.id))
                    }
                } label: {
                    SidebarRowLabel(title: entry.tool.title, systemImage: entry.tool.systemImage, tint: entry.tint)
                        .tag(MacSidebarSelection<Destination>.tool(entry.tool.id))
                }
            }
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
