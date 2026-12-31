import Foundation

/// Persisted Mac main-window navigation route and sidebar visibility across app launches.
public struct MacSessionState: Equatable, Hashable, Codable, Sendable {
    /// Active extra tool identifier, or `nil` for Studio Home / the primary tool.
    public var activeToolID: String?
    /// Active sub-page identifier within `activeToolID`, or `nil` for the tool overview.
    public var activePage: String?
    /// Whether the navigation split view sidebar column is hidden.
    public var isSidebarHidden: Bool

    public init(
        activeToolID: String? = nil,
        activePage: String? = nil,
        isSidebarHidden: Bool = false
    ) {
        self.activeToolID = activeToolID
        self.activePage = activePage
        self.isSidebarHidden = isSidebarHidden
    }
}

/// Persists and validates the last Mac session route in `UserDefaults`.
public enum MacSessionStateStore: Sendable {
    public static let defaultsKey = "session.macLastRoute"

    /// Loads the saved session state from `defaults`, returning defaults when absent or corrupt.
    public static func load(from defaults: UserDefaults = .standard) -> MacSessionState {
        guard let data = defaults.data(forKey: defaultsKey) else {
            return MacSessionState()
        }
        return (try? JSONDecoder().decode(MacSessionState.self, from: data)) ?? MacSessionState()
    }

    /// Saves `state` to `defaults`.
    public static func save(_ state: MacSessionState, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    /// Removes any saved session state from `defaults`.
    public static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }

    /// Resets `activeToolID` and `activePage` if the tool is no longer enabled, preserving `isSidebarHidden`.
    public static func validated(
        _ state: MacSessionState,
        enabledToolIDs: Set<String>
    ) -> MacSessionState {
        guard let toolID = state.activeToolID else {
            return state
        }
        guard enabledToolIDs.contains(toolID) else {
            return MacSessionState(
                activeToolID: nil,
                activePage: nil,
                isSidebarHidden: state.isSidebarHidden
            )
        }
        return state
    }
}
