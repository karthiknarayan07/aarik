import Foundation
import Observation

extension SidebarTint: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "blue": self = .blue
        case "green": self = .green
        case "orange": self = .orange
        case "red": self = .red
        case "purple": self = .purple
        case "pink": self = .pink
        case "teal": self = .teal
        case "indigo": self = .indigo
        case "yellow": self = .yellow
        case "gray": self = .gray
        default: self = .blue
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        let raw: String =
            switch self {
            case .blue: "blue"
            case .green: "green"
            case .orange: "orange"
            case .red: "red"
            case .purple: "purple"
            case .pink: "pink"
            case .teal: "teal"
            case .indigo: "indigo"
            case .yellow: "yellow"
            case .gray: "gray"
            }
        try container.encode(raw)
    }
}

/// Identifies a navigable workbench destination inside a studio workspace tab.
public enum StudioTabDestination: Equatable, Hashable, Codable, Sendable {
    case home
    case ask
    case media(page: String?)
    case suite(toolID: String, page: String?)
}

/// Represents a single open tab in the Creator Studio workbench tab strip.
public struct StudioWorkspaceTab: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public var destination: StudioTabDestination
    public var title: String
    public var systemImage: String
    public var tint: SidebarTint
    public var isPinned: Bool

    public init(
        id: UUID = UUID(),
        destination: StudioTabDestination,
        title: String,
        systemImage: String,
        tint: SidebarTint = .blue,
        isPinned: Bool = false
    ) {
        self.id = id
        self.destination = destination
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.isPinned = isPinned
    }
}

/// Manages open multi-tool workbench tabs, active selection, pinning, and persistence.
@MainActor
@Observable
public final class StudioWorkspaceTabStore {
    public static let maxTabs = 12
    public static let defaultsKey = "workbench.openTabs.v1"

    private struct PersistedState: Codable {
        let tabs: [StudioWorkspaceTab]
        let activeTabID: UUID
    }

    @ObservationIgnored private let defaults: UserDefaults?

    public private(set) var tabs: [StudioWorkspaceTab]
    public private(set) var activeTabID: UUID

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let defaults,
            let data = defaults.data(forKey: Self.defaultsKey),
            let decoded = try? JSONDecoder().decode(PersistedState.self, from: data),
            !decoded.tabs.isEmpty
        {
            var sanitized = Self.sanitizeLoadedTabs(decoded.tabs)
            if sanitized.isEmpty {
                sanitized = [Self.makeHomeTab()]
            }
            self.tabs = sanitized
            if sanitized.contains(where: { $0.id == decoded.activeTabID }) {
                self.activeTabID = decoded.activeTabID
            } else {
                self.activeTabID = sanitized[0].id
            }
        } else {
            let homeTab = Self.makeHomeTab()
            self.tabs = [homeTab]
            self.activeTabID = homeTab.id
        }
    }

    /// The currently active workspace tab.
    public var activeTab: StudioWorkspaceTab {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs.first ?? Self.makeHomeTab()
    }

    /// Activates the tab matching `id`, if present.
    public func selectTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        persist()
    }

    /// Activates the tab at a 0-based index (used for keyboard shortcuts such as ⌘1–⌘9).
    public func selectTab(at index: Int) {
        guard index >= 0, index < tabs.count else { return }
        activeTabID = tabs[index].id
        persist()
    }

    /// Moves focus to the next tab in the strip, wrapping cleanly from the last tab to the first.
    public func selectNextTab() {
        guard tabs.count > 1 else { return }
        let currentIndex = tabs.firstIndex(where: { $0.id == activeTabID }) ?? 0
        let nextIndex = (currentIndex + 1) % tabs.count
        activeTabID = tabs[nextIndex].id
        persist()
    }

    /// Moves focus to the previous tab in the strip, wrapping cleanly from the first tab to the last.
    public func selectPreviousTab() {
        guard tabs.count > 1 else { return }
        let currentIndex = tabs.firstIndex(where: { $0.id == activeTabID }) ?? 0
        let previousIndex = (currentIndex - 1 + tabs.count) % tabs.count
        activeTabID = tabs[previousIndex].id
        persist()
    }

    /// Focuses an existing tab with the same destination, or opens a new tab if none matches.
    @discardableResult
    public func openOrFocus(
        destination: StudioTabDestination,
        title: String,
        systemImage: String,
        tint: SidebarTint = .blue
    ) -> StudioWorkspaceTab {
        if let existing = tabs.first(where: { $0.destination == destination }) {
            activeTabID = existing.id
            persist()
            return existing
        }
        return openInNewTab(
            destination: destination,
            title: title,
            systemImage: systemImage,
            tint: tint
        )
    }

    /// Opens a new unpinned tab for `destination`, recycling the oldest unpinned inactive tab when full.
    @discardableResult
    public func openInNewTab(
        destination: StudioTabDestination,
        title: String,
        systemImage: String,
        tint: SidebarTint = .blue
    ) -> StudioWorkspaceTab {
        evictIfNeededForNewTab()
        let newTab = StudioWorkspaceTab(
            destination: destination,
            title: title,
            systemImage: systemImage,
            tint: tint,
            isPinned: false
        )
        tabs.append(newTab)
        activeTabID = newTab.id
        persist()
        return newTab
    }

    /// Updates the active tab in-place if it is not Home, or opens/focuses a tab when Home is active.
    public func updateActiveDestination(
        _ destination: StudioTabDestination,
        title: String,
        systemImage: String,
        tint: SidebarTint = .blue
    ) {
        guard let activeIndex = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            openOrFocus(destination: destination, title: title, systemImage: systemImage, tint: tint)
            return
        }

        if tabs[activeIndex].destination == .home {
            if destination == .home {
                return
            }
            openOrFocus(destination: destination, title: title, systemImage: systemImage, tint: tint)
            return
        }

        if destination == .home, let homeTab = tabs.first(where: { $0.destination == .home }) {
            activeTabID = homeTab.id
            persist()
            return
        }

        tabs[activeIndex].destination = destination
        tabs[activeIndex].title = title
        tabs[activeIndex].systemImage = systemImage
        tabs[activeIndex].tint = tint
        persist()
    }

    /// Closes the tab matching `id`, protecting the pinned Home tab and the last remaining tab.
    public func closeTab(id: UUID) {
        guard tabs.count > 1 else { return }
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let target = tabs[index]
        if target.destination == .home && target.isPinned {
            return
        }

        let wasActive = target.id == activeTabID
        tabs.remove(at: index)

        if wasActive {
            let neighborIndex = min(index, tabs.count - 1)
            activeTabID = tabs[neighborIndex].id
        }
        persist()
    }

    /// Closes the currently active tab if it is closable.
    public func closeActiveTab() {
        closeTab(id: activeTabID)
    }

    /// Closes all unpinned tabs except the tab matching `id` (and always preserves pinned tabs).
    public func closeOtherTabs(keeping id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        let filtered = tabs.filter { tab in
            tab.id == id || tab.isPinned || tab.destination == .home
        }
        guard !filtered.isEmpty, filtered.count != tabs.count else { return }
        tabs = filtered
        if !tabs.contains(where: { $0.id == activeTabID }) {
            activeTabID = id
        }
        persist()
    }

    /// Toggles the pinned state of the tab matching `id`, keeping the Home tab permanently pinned.
    public func togglePin(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs[index].destination == .home {
            tabs[index].isPinned = true
            return
        }
        tabs[index].isPinned.toggle()
        persist()
    }

    /// Saves the current tab strip and active selection to `UserDefaults`, if configured.
    public func persist() {
        guard let defaults else { return }
        let state = PersistedState(tabs: tabs, activeTabID: activeTabID)
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    // MARK: - Private Helpers

    private static func makeHomeTab() -> StudioWorkspaceTab {
        StudioWorkspaceTab(
            destination: .home,
            title: "Studio",
            systemImage: "sparkles.rectangle.stack.fill",
            tint: .blue,
            isPinned: true
        )
    }

    private static func sanitizeLoadedTabs(_ loaded: [StudioWorkspaceTab]) -> [StudioWorkspaceTab] {
        var seenIDs = Set<UUID>()
        var uniqueTabs: [StudioWorkspaceTab] = []
        for tab in loaded where seenIDs.insert(tab.id).inserted {
            uniqueTabs.append(tab)
        }

        if let homeIndex = uniqueTabs.firstIndex(where: { $0.destination == .home }) {
            uniqueTabs[homeIndex].isPinned = true
        } else {
            uniqueTabs.insert(makeHomeTab(), at: 0)
        }

        if uniqueTabs.count > maxTabs {
            var trimmed = Array(uniqueTabs.prefix(maxTabs))
            if !trimmed.contains(where: { $0.destination == .home }),
                let homeTab = uniqueTabs.first(where: { $0.destination == .home })
            {
                trimmed[0] = homeTab
            }
            return trimmed
        }
        return uniqueTabs
    }

    private func evictIfNeededForNewTab() {
        while tabs.count >= Self.maxTabs {
            if let oldestUnpinnedInactive = tabs.firstIndex(where: { !$0.isPinned && $0.id != activeTabID }) {
                tabs.remove(at: oldestUnpinnedInactive)
            } else if let oldestUnpinned = tabs.firstIndex(where: { !$0.isPinned }) {
                tabs.remove(at: oldestUnpinned)
            } else if let oldestNonHomeInactive = tabs.firstIndex(where: {
                $0.destination != .home && $0.id != activeTabID
            }) {
                tabs.remove(at: oldestNonHomeInactive)
            } else if let oldestNonHome = tabs.firstIndex(where: { $0.destination != .home }) {
                tabs.remove(at: oldestNonHome)
            } else {
                break
            }
        }
    }
}
