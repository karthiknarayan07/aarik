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
        @State private var activeExtraToolID: String?
        /// The independent tool's page that is showing; nil is its overview.
        @State private var extraToolPage: String?
        let extraTools: [MacExtraTool]
        @Binding var requestedToolRoute: MacToolRoute?
        let onOpenCommandPalette: (() -> Void)?
        let homeHeader: (() -> AnyView)?
        let studioHome: (() -> AnyView)?
        let canGoBack: Bool
        let canGoForward: Bool
        let onGoBack: (() -> Void)?
        let onGoForward: (() -> Void)?
        let onRouteChanged: ((String?, String?) -> Void)?

        public init(
            module: Module, services: AppServices, sidebarVisibility: Binding<NavigationSplitViewVisibility>,
            extraTools: [MacExtraTool] = [],
            requestedToolRoute: Binding<MacToolRoute?> = .constant(nil),
            onOpenCommandPalette: (() -> Void)? = nil,
            homeHeader: (() -> AnyView)? = nil,
            studioHome: (() -> AnyView)? = nil,
            canGoBack: Bool = false,
            canGoForward: Bool = false,
            onGoBack: (() -> Void)? = nil,
            onGoForward: (() -> Void)? = nil,
            onRouteChanged: ((String?, String?) -> Void)? = nil
        ) {
            self.module = module
            self.services = services
            self._sidebarVisibility = sidebarVisibility
            self.extraTools = extraTools
            self._requestedToolRoute = requestedToolRoute
            self.onOpenCommandPalette = onOpenCommandPalette
            self.homeHeader = homeHeader
            self.studioHome = studioHome
            self.canGoBack = canGoBack
            self.canGoForward = canGoForward
            self.onGoBack = onGoBack
            self.onGoForward = onGoForward
            self.onRouteChanged = onRouteChanged
        }

        public init(
            module: Module, services: AppServices, sidebarVisibility: Binding<NavigationSplitViewVisibility>,
            extraTool: (any Tool)? = nil, extraToolPages: [ExtraToolPage] = [],
            extraToolView: ((String?, @escaping (String) -> Void) -> AnyView)? = nil,
            requestedExtraToolPage: Binding<String?> = .constant(nil)
        ) {
            let tools: [MacExtraTool] =
                if let extraTool, let extraToolView {
                    [MacExtraTool(tool: extraTool, tint: .orange, pages: extraToolPages, view: extraToolView)]
                } else {
                    []
                }
            let route = Binding<MacToolRoute?> {
                guard let extraTool, let page = requestedExtraToolPage.wrappedValue else { return nil }
                return MacToolRoute(toolID: extraTool.id, page: page)
            } set: { newValue in
                requestedExtraToolPage.wrappedValue = newValue?.page
            }
            self.init(
                module: module, services: services, sidebarVisibility: sidebarVisibility,
                extraTools: tools, requestedToolRoute: route)
        }

        private var showsAsk: Bool { services.assistantAvailability.isAvailable }
        private var activeExtraTool: MacExtraTool? {
            guard let activeExtraToolID else { return nil }
            return extraTools.first { $0.tool.id == activeExtraToolID }
        }
        private var showsExtraTool: Bool { activeExtraTool != nil }

        private var windowTitle: String {
            activeExtraTool?.tool.title ?? AppInfo.displayName
        }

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
                    module: module, showsAsk: showsAsk, activeExtraToolID: $activeExtraToolID,
                    extraToolPage: $extraToolPage, extraTools: extraTools)
            } detail: {
                page
                    .navigationTitle(windowTitle)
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
                if selection != nil {
                    activeExtraToolID = nil
                    extraToolPage = nil
                }
                if selection == .home {
                    onRouteChanged?(nil, nil)
                }
            }
            .onChange(of: activeExtraToolID) { _, newToolID in
                let normalizedPage = newToolID == nil ? nil : extraToolPage.flatMap { $0.isEmpty ? nil : $0 }
                onRouteChanged?(newToolID, normalizedPage)
            }
            .onChange(of: extraToolPage) { _, newPage in
                guard let activeExtraToolID else { return }
                let normalizedPage = newPage.flatMap { $0.isEmpty ? nil : $0 }
                onRouteChanged?(activeExtraToolID, normalizedPage)
            }
            .onChange(of: requestedToolRoute, initial: true) { _, route in
                guard let route,
                    let entry = extraTools.first(where: { $0.tool.id == route.toolID }),
                    route.page == nil || entry.pages.contains(where: { $0.id == route.page })
                else { return }
                module.selection = nil
                activeExtraToolID = entry.tool.id
                extraToolPage = route.page
                requestedToolRoute = nil
            }
        }

        @ViewBuilder private var page: some View {
            if let entry = activeExtraTool {
                entry.view(extraToolPage) { extraToolPage = $0.isEmpty ? nil : $0 }
            } else {
                toolPage
            }
        }

        @ViewBuilder private var toolPage: some View {
            switch module.selection {
            case .home:
                if let studioHome {
                    studioHome()
                } else if let homeHeader {
                    VStack(spacing: 0) {
                        homeHeader()
                        Divider()
                        module.homeSummary()
                    }
                } else {
                    module.homeSummary()
                }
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
            if onGoBack != nil || onGoForward != nil {
                ToolbarItemGroup(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left") {
                        onGoBack?()
                    }
                    .disabled(!canGoBack)
                    .help("Back (⌘[)")

                    Button("Forward", systemImage: "chevron.right") {
                        onGoForward?()
                    }
                    .disabled(!canGoForward)
                    .help("Forward (⌘])")
                }
            }
            if !showsExtraTool, let destination = module.selection?.destination {
                module.toolbar(for: destination)
            }
            if let onOpenCommandPalette {
                ToolbarItem(id: "shell.commandPalette", placement: .primaryAction) {
                    Button("Quick Jump", systemImage: "command", action: onOpenCommandPalette)
                        .help("Open Command Palette (⌘K)")
                }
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
