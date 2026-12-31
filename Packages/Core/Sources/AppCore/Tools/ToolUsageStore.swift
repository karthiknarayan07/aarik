import Foundation
import Observation

/// One recorded tool or sub-page launch for quick re-entry across launchers and hubs.
public struct ToolLaunchRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let toolID: String
    public let page: String?
    public let timestamp: Date

    public init(toolID: String, page: String? = nil, timestamp: Date = .now) {
        self.id = page.map { "\(toolID).\($0)" } ?? toolID
        self.toolID = toolID
        self.page = page
        self.timestamp = timestamp
    }
}

/// Tracks pinned favorite tools and recently opened tool pages across macOS and iOS hubs.
@MainActor
@Observable
public final class ToolUsageStore {
    private enum Keys {
        static let pinned = "toolUsage.pinnedToolIDs"
        static let recents = "toolUsage.recentEntries"
    }

    public static let maxRecentCount = 12

    private let defaults: UserDefaults

    public private(set) var pinnedToolIDs: [String]
    public private(set) var recentEntries: [ToolLaunchRecord]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.pinnedToolIDs = defaults.stringArray(forKey: Keys.pinned) ?? []
        if let data = defaults.data(forKey: Keys.recents),
            let decoded = try? JSONDecoder().decode([ToolLaunchRecord].self, from: data)
        {
            self.recentEntries = decoded
        } else {
            self.recentEntries = []
        }
    }

    public func isPinned(_ toolID: String) -> Bool {
        pinnedToolIDs.contains(toolID)
    }

    public func togglePin(toolID: String) {
        if let index = pinnedToolIDs.firstIndex(of: toolID) {
            pinnedToolIDs.remove(at: index)
        } else {
            pinnedToolIDs.append(toolID)
        }
        defaults.set(pinnedToolIDs, forKey: Keys.pinned)
    }

    public func recordLaunch(toolID: String, page: String? = nil, at date: Date = .now) {
        let record = ToolLaunchRecord(toolID: toolID, page: page, timestamp: date)
        recentEntries.removeAll { $0.id == record.id }
        recentEntries.insert(record, at: 0)
        if recentEntries.count > Self.maxRecentCount {
            recentEntries = Array(recentEntries.prefix(Self.maxRecentCount))
        }
        persistRecents()
    }

    public func clearRecents() {
        recentEntries = []
        defaults.removeObject(forKey: Keys.recents)
    }

    /// Returns `allIDs` ordered with pinned tools first, then recently used tools, then the rest.
    public func orderedToolIDs(from allIDs: [String]) -> [String] {
        let valid = Set(allIDs)
        var ordered: [String] = []
        var seen: Set<String> = []

        for id in pinnedToolIDs where valid.contains(id) && seen.insert(id).inserted {
            ordered.append(id)
        }
        for entry in recentEntries where valid.contains(entry.toolID) && seen.insert(entry.toolID).inserted {
            ordered.append(entry.toolID)
        }
        for id in allIDs where seen.insert(id).inserted {
            ordered.append(id)
        }
        return ordered
    }

    private func persistRecents() {
        if let data = try? JSONEncoder().encode(recentEntries) {
            defaults.set(data, forKey: Keys.recents)
        }
    }
}
