#if os(macOS)
    import AppCore
    import AppServices
    import SwiftUI

    /// The main window's content. The shell owns the sidebar's app items (Home, Ask) and the Tools section, and hosts one
    /// tool scene that supplies its pages, Home summary, toolbar items, inspector and dialogs. The sidebar's visibility is
    /// the window's own.
    public struct MacRootView<Module: MacToolScene>: View {
        let module: Module
        let services: AppServices
        @Binding var sidebarVisibility: NavigationSplitViewVisibility
        @State private var showsExtraTool = false
        /// The independent tool's page that is showing; nil is its overview.
        @State private var extraToolPage: String?
        let extraTool: (any Tool)?
        let extraToolPages: [ExtraToolPage]
        /// Builds the independent tool's page for the selected page id (nil for its overview); the second argument
        /// opens another of its pages.
        let extraToolView: ((String?, @escaping (String) -> Void) -> AnyView)?
        /// A page the app asks to show (a Finder service, for one): taken, then cleared back to nil.
        @Binding var requestedExtraToolPage: String?

        public init(
            module: Module, services: AppServices, sidebarVisibility: Binding<NavigationSplitViewVisibility>,
            extraTool: (any Tool)? = nil, extraToolPages: [ExtraToolPage] = [],
            extraToolView: ((String?, @escaping (String) -> Void) -> AnyView)? = nil,
            requestedExtraToolPage: Binding<String?> = .constant(nil)
        ) {
            self._requestedExtraToolPage = requestedExtraToolPage
            self.module = module
            self.services = services
            self.extraTool = extraTool
            self.extraToolPages = extraToolPages
            self.extraToolView = extraToolView
            self._sidebarVisibility = sidebarVisibility
        }

        private var showsAsk: Bool { services.assistantAvailability.isAvailable }

        /// The inspector is the person's choice for the whole window, never the page's. Showing or hiding it with the
        /// page made macOS resize the window, and the content jump, on every switch to or from a page without one.
        private var inspectorShown: Binding<Bool> {
            Binding {
                !showsExtraTool && module.isInspectorPresented
            } set: {
                module.isInspectorPresented = $0
            }
        }

        public var body: some View {
            NavigationSplitView(columnVisibility: $sidebarVisibility) {
                MacSidebarView(
                    module: module, showsAsk: showsAsk, showsExtraTool: $showsExtraTool, extraTool: extraTool,
                    extraToolPages: extraToolPages, extraToolPage: $extraToolPage)
            } detail: {
                page
                    .navigationTitle(AppInfo.displayName)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaBar(edge: .bottom) { module.bottomBar() }
                    .inspector(isPresented: inspectorShown) {
                        inspector.inspectorColumnWidth(min: 260, ideal: 300, max: 420)
                    }
                    .modifier(module.searchModifier(for: showsExtraTool ? nil : module.selection?.destination))
                    .toolbar { toolbar }
            }
            .modifier(module.dialogs)
            .onChange(of: module.selection) { _, selection in
                if selection != nil { showsExtraTool = false }
            }
            .onChange(of: requestedExtraToolPage, initial: true) { _, page in
                guard let page, extraTool != nil, extraToolPages.contains(where: { $0.id == page }) else { return }
                module.selection = nil
                showsExtraTool = true
                extraToolPage = page
                requestedExtraToolPage = nil
            }
        }

        @ViewBuilder private var page: some View {
            if showsExtraTool, let extraToolView {
                extraToolView(extraToolPage) { extraToolPage = $0 }
            } else {
                toolPage
            }
        }

        @ViewBuilder private var toolPage: some View {
            switch module.selection {
            case .home: module.homeSummary()
            case .ask: MacAskView(chat: services.assistantChat)
            case .page(let destination): module.detail(for: destination)
            case nil: module.detail(for: nil)
            }
        }

        @ViewBuilder private var inspector: some View {
            switch module.selection {
            case .home: module.inspector(for: nil)
            case .ask: MacChatHistoryView(chat: services.assistantChat)
            case .page(let destination): module.inspector(for: destination)
            case nil: module.inspector(for: nil)
            }
        }

        /// The tool's items only on the tool's pages. New Chat and the inspector button stay on every page (disabled
        /// where they don't apply), so the title bar always has items and its height, and with it the window's frame,
        /// never changes with the page.
        @ToolbarContentBuilder private var toolbar: some ToolbarContent {
            if !showsExtraTool, let destination = module.selection?.destination {
                module.toolbar(for: destination)
            }
            if showsAsk {
                // ⌘N belongs to File → New Chat.
                ToolbarItem(id: "shell.newChat", placement: .primaryAction) {
                    Button("New Chat", systemImage: "square.and.pencil") { services.assistantChat.newChat() }
                        .disabled(showsExtraTool || module.selection != .ask)
                        .help("Start a new chat (⌘N)")
                }
            }
            ToolbarItem(id: "shell.inspector", placement: .primaryAction) {
                InspectorToggle(
                    isEnabled: !showsExtraTool,
                    isPresented: Binding(
                        get: { module.isInspectorPresented }, set: { module.isInspectorPresented = $0 }))
            }
        }
    }

    private struct InspectorToggle: View {
        let isEnabled: Bool
        @Binding var isPresented: Bool

        var body: some View {
            Button {
                isPresented.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .disabled(!isEnabled)
            .help(isPresented ? "Hide Inspector (⌥⌘I)" : "Show Inspector (⌥⌘I)")
            .accessibilityLabel(isPresented ? "Hide Inspector" : "Show Inspector")
        }
    }
#endif
