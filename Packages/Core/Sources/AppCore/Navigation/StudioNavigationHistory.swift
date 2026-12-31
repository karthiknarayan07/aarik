import Observation

/// Identifies a visited studio destination by tool identifier and optional sub-page.
public struct StudioNavEntry: Equatable, Hashable, Codable, Sendable {
    public let toolID: String
    public let page: String?

    public init(toolID: String, page: String? = nil) {
        self.toolID = toolID
        self.page = page
    }
}

/// Bounded browser-style back/forward navigation history for studio tool routing.
@MainActor
@Observable
public final class StudioNavigationHistory {
    public static let maxEntries = 50

    public private(set) var entries: [StudioNavEntry] = []
    public private(set) var currentIndex: Int = -1

    public init() {}

    /// The currently active navigation entry, or `nil` when history is empty.
    public var current: StudioNavEntry? {
        guard currentIndex >= 0, currentIndex < entries.count else {
            return nil
        }
        return entries[currentIndex]
    }

    /// Returns `true` when there is a previous destination to step back to.
    public var canGoBack: Bool {
        currentIndex > 0
    }

    /// Returns `true` when there is a forward destination to step forward to.
    public var canGoForward: Bool {
        currentIndex >= 0 && currentIndex < entries.count - 1
    }

    /// Appends a new destination, dropping any forward tail and trimming entries past `maxEntries`.
    public func record(_ entry: StudioNavEntry) {
        guard current != entry else { return }

        if currentIndex >= 0, currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)..<entries.count)
        }

        entries.append(entry)
        currentIndex = entries.count - 1

        if entries.count > Self.maxEntries {
            let overflow = entries.count - Self.maxEntries
            entries.removeFirst(overflow)
            currentIndex = max(0, currentIndex - overflow)
        }
    }

    /// Moves one step back in history and returns the newly active destination, if available.
    @discardableResult
    public func goBack() -> StudioNavEntry? {
        guard canGoBack else { return nil }
        currentIndex -= 1
        return current
    }

    /// Moves one step forward in history and returns the newly active destination, if available.
    @discardableResult
    public func goForward() -> StudioNavEntry? {
        guard canGoForward else { return nil }
        currentIndex += 1
        return current
    }

    /// Resets the history stack and clears the active index.
    public func clear() {
        entries.removeAll()
        currentIndex = -1
    }
}
