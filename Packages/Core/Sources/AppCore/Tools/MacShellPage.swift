import Foundation

/// A page of the Mac main window: the shell's own Home and Ask, or one of the hosted tool's pages.
public enum MacShellPage<Destination: Hashable & Sendable>: Hashable, Sendable {
    /// The app-level summary the tool provides (`MacToolScene.homeSummary()`).
    case home
    /// The assistant chat; listed only while Apple Intelligence is available.
    case ask
    /// A page the hosted tool lists under its own row in the Tools section.
    case page(Destination)

    /// The tool's page, nil for Home and Ask.
    public var destination: Destination? {
        if case .page(let destination) = self { destination } else { nil }
    }
}

/// One row under an independent tool's group in the sidebar, such as one of the PDF tool's actions.
public struct ExtraToolPage: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let tint: SidebarTint

    public init(id: String, title: String, systemImage: String, tint: SidebarTint) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
    }
}

public struct MacExtraToolDescriptor: Equatable, Sendable {
    public let id: String
    public let pageIDs: [String]

    public init(id: String, pageIDs: [String]) {
        self.id = id
        self.pageIDs = pageIDs
    }
}

public struct MacToolRoute: Equatable, Hashable, Sendable {
    public let toolID: String
    public let page: String?

    public init(toolID: String, page: String? = nil) {
        self.toolID = toolID
        self.page = page
    }
}

/// The selection of a sidebar that also hosts an independent tool: one of the hosted tool's pages, the independent
/// tool itself (its overview), or one page of the independent tool.
public enum MacSidebarSelection<Destination: Hashable & Sendable>: Hashable, Sendable {
    case page(MacShellPage<Destination>)
    case tool(String)
    case toolPage(tool: String, page: String)
}

/// What the Mac sidebar lists: Home, Ask (when available) and the tool's pages as one group under Tools. The shell
/// draws it and asks this type, so the decisions are testable without a window.
public struct MacSidebarModel<Destination: Hashable & Sendable>: Equatable {
    public let showsAsk: Bool
    /// The tool's pages, in its own order.
    public let tool: ToolSidebarModel<Destination>

    public init(showsAsk: Bool, tool sections: [ToolSidebarSection<Destination>]) {
        self.showsAsk = showsAsk
        self.tool = ToolSidebarModel(sections)
    }

    /// The tool's rows, flat: the tool's group has no sub-headings.
    public var toolRows: [ToolSidebarModel<Destination>.Row] { tool.sections.flatMap(\.rows) }

    /// Every page the sidebar can select, top to bottom.
    public var selectablePages: [MacShellPage<Destination>] {
        [.home] + (showsAsk ? [.ask] : []) + tool.selectableDestinations.map(MacShellPage.page)
    }

    /// Accept only the hosted pages and the additional tools offered by this shell.
    public func accepts(
        _ selection: MacSidebarSelection<Destination>, additionalTools: [MacExtraToolDescriptor]
    ) -> Bool {
        switch selection {
        case .page(let page): accepts(page)
        case .tool(let id): additionalTools.contains { $0.id == id }
        case .toolPage(let id, let page):
            additionalTools.contains { $0.id == id && $0.pageIDs.contains(page) }
        }
    }

    /// Accept only the hosted pages and the additional tool offered by this shell.
    public func accepts(
        _ selection: MacSidebarSelection<Destination>, additionalToolID: String?, additionalToolPages: [String] = []
    ) -> Bool {
        let extra = additionalToolID.map { [MacExtraToolDescriptor(id: $0, pageIDs: additionalToolPages)] } ?? []
        return accepts(selection, additionalTools: extra)
    }

    /// Whether a click may change the selection to this: a listed row, or nothing.
    public func accepts(_ page: MacShellPage<Destination>?) -> Bool {
        page.map(selectablePages.contains) ?? true
    }
}
