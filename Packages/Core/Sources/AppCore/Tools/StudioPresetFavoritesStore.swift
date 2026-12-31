import Foundation
import Observation

/// A reusable tool preset saved for quick re-run and pinning across macOS and iOS hubs.
public struct StudioSavedPreset: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String
    public var toolID: String
    public var page: String?
    public var systemImage: String
    public var tint: SidebarTint
    public var parameters: [String: String]
    public var isPinned: Bool
    public var lastUsedAt: Date
    public var useCount: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String = "",
        toolID: String,
        page: String? = nil,
        systemImage: String,
        tint: SidebarTint = .blue,
        parameters: [String: String] = [:],
        isPinned: Bool = false,
        lastUsedAt: Date = .now,
        useCount: Int = 0
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.toolID = toolID
        self.page = page
        self.systemImage = systemImage
        self.tint = tint
        self.parameters = parameters
        self.isPinned = isPinned
        self.lastUsedAt = lastUsedAt
        self.useCount = max(0, useCount)
    }

    /// Curated offline starter favorites seeded when no saved presets exist yet.
    public static let starterDefaults: [StudioSavedPreset] = [
        StudioSavedPreset(
            id: "convert.shrink.sharing",
            title: "Shrink for Sharing",
            subtitle: "1080p HEVC at balanced bitrate for fast sharing",
            toolID: "convert",
            page: nil,
            systemImage: "film",
            tint: .blue,
            parameters: ["preset": "sharing", "resolution": "1080p", "codec": "hevc"],
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_700_000_600),
            useCount: 0
        ),
        StudioSavedPreset(
            id: "pdf.extractTables.csv",
            title: "Extract PDF Tables → CSV",
            subtitle: "Detect tables offline and export clean CSV rows",
            toolID: "pdf",
            page: "extractTables",
            systemImage: "tablecells",
            tint: .orange,
            parameters: ["format": "csv"],
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_700_000_500),
            useCount: 0
        ),
        StudioSavedPreset(
            id: "convert.exifGalleryFrame",
            title: "EXIF Gallery Frame",
            subtitle: "Add a clean Polaroid border with camera lens metadata",
            toolID: "convert",
            page: "watermark-frame",
            systemImage: "photo.artframe",
            tint: .indigo,
            parameters: ["style": "polaroid", "showEXIF": "true"],
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_700_000_400),
            useCount: 0
        ),
        StudioSavedPreset(
            id: "filelab.archivePeek.zip",
            title: "Archive Peek (.zip)",
            subtitle: "Inspect ZIP contents safely before extracting",
            toolID: "filelab",
            page: "archive-peek",
            systemImage: "archivebox",
            tint: .purple,
            parameters: ["format": "zip", "mode": "peek"],
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_700_000_300),
            useCount: 0
        ),
        StudioSavedPreset(
            id: "metadata.stripGPSAndEXIF",
            title: "Strip GPS & EXIF",
            subtitle: "Remove location coordinates and camera tags into a clean copy",
            toolID: "metadata",
            page: "scrub",
            systemImage: "shield.checkered",
            tint: .green,
            parameters: ["scope": "gps-exif", "output": "copy"],
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_700_000_200),
            useCount: 0
        ),
        StudioSavedPreset(
            id: "cleaner.cleanDuplicates",
            title: "Clean Duplicates",
            subtitle: "Find exact duplicate files safely and send extras to Trash",
            toolID: "cleaner",
            page: "duplicates",
            systemImage: "doc.on.doc",
            tint: .teal,
            parameters: ["match": "sha256", "action": "trash"],
            isPinned: true,
            lastUsedAt: Date(timeIntervalSince1970: 1_700_000_100),
            useCount: 0
        ),
    ]
}

/// Manages saved tool presets, pinned favorites, recency ordering, and fault-isolated persistence.
@MainActor
@Observable
public final class StudioPresetFavoritesStore {
    public static let maxPresets = 40
    public static let maxPinned = 12
    public static let defaultStorageKey = "studio.presetFavorites.v1"

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored public let storageKey: String

    public private(set) var presets: [StudioSavedPreset]

    public init(
        defaults: UserDefaults? = nil,
        storageKey: String = StudioPresetFavoritesStore.defaultStorageKey
    ) {
        self.defaults = defaults
        self.storageKey = storageKey

        if let defaults,
            let data = defaults.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(LossyCodableArray<StudioSavedPreset>.self, from: data)
        {
            if decoded.elements.isEmpty && decoded.droppedCount > 0 {
                self.presets = Self.sanitized(StudioSavedPreset.starterDefaults)
            } else {
                self.presets = Self.sanitized(decoded.elements)
            }
        } else {
            self.presets = Self.sanitized(StudioSavedPreset.starterDefaults)
        }
    }

    /// Pinned favorite presets sorted by most recently used first.
    public var pinnedPresets: [StudioSavedPreset] {
        presets
            .filter(\.isPinned)
            .sorted(by: Self.isOrderedBefore)
    }

    /// All saved presets sorted by most recently used first.
    public var recentPresets: [StudioSavedPreset] {
        presets.sorted(by: Self.isOrderedBefore)
    }

    /// Inserts a new preset or updates an existing preset with the same `id`, enforcing capacity limits.
    public func save(_ preset: StudioSavedPreset) {
        var candidate = preset
        candidate.useCount = max(0, candidate.useCount)

        if let existingIndex = presets.firstIndex(where: { $0.id == candidate.id }) {
            let existingWasPinned = presets[existingIndex].isPinned
            if !existingWasPinned && candidate.isPinned && pinnedCount >= Self.maxPinned {
                candidate.isPinned = false
            }
            presets[existingIndex] = candidate
        } else {
            if candidate.isPinned && pinnedCount >= Self.maxPinned {
                candidate.isPinned = false
            }
            presets.append(candidate)
        }

        evictIfNeeded(protectingID: candidate.id)
        persist()
    }

    /// Toggles the pinned state for `id`, enforcing `maxPinned` when pinning.
    public func togglePin(id: String) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        if presets[index].isPinned {
            presets[index].isPinned = false
            persist()
            return
        }
        guard pinnedCount < Self.maxPinned else { return }
        presets[index].isPinned = true
        persist()
    }

    /// Increments `useCount` and updates `lastUsedAt` for the preset matching `id`.
    public func recordUse(id: String, now: Date = .now) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[index].useCount += 1
        presets[index].lastUsedAt = now
        persist()
    }

    /// Removes the preset matching `id`, if present.
    public func remove(id: String) {
        let countBefore = presets.count
        presets.removeAll(where: { $0.id == id })
        guard presets.count != countBefore else { return }
        persist()
    }

    /// Restores the curated default starter presets and persists the reset state.
    public func resetToDefaults() {
        presets = Self.sanitized(StudioSavedPreset.starterDefaults)
        persist()
    }

    /// Returns all saved presets belonging to `toolID`, with pinned presets first and then by recency.
    public func presets(forToolID toolID: String) -> [StudioSavedPreset] {
        presets
            .filter { $0.toolID == toolID }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned
                }
                return Self.isOrderedBefore(lhs, rhs)
            }
    }

    /// Persists the current preset list to `UserDefaults`, if configured.
    public func persist() {
        guard let defaults else { return }
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: storageKey)
        }
    }

    // MARK: - Private Helpers

    private var pinnedCount: Int {
        presets.filter(\.isPinned).count
    }

    private func evictIfNeeded(protectingID: String) {
        while presets.count > Self.maxPresets {
            if let victimIndex = indexOfLeastRecentEvictionCandidate(
                unpinnedOnly: true,
                excludingID: protectingID
            ) {
                presets.remove(at: victimIndex)
            } else if let victimIndex = indexOfLeastRecentEvictionCandidate(
                unpinnedOnly: true,
                excludingID: nil
            ) {
                presets.remove(at: victimIndex)
            } else if let victimIndex = indexOfLeastRecentEvictionCandidate(
                unpinnedOnly: false,
                excludingID: protectingID
            ) {
                presets.remove(at: victimIndex)
            } else {
                presets.removeFirst()
            }
        }
    }

    private func indexOfLeastRecentEvictionCandidate(unpinnedOnly: Bool, excludingID: String?) -> Int? {
        var bestIndex: Int?
        for index in presets.indices {
            let item = presets[index]
            if unpinnedOnly && item.isPinned { continue }
            if let excludingID, item.id == excludingID { continue }
            if let currentBest = bestIndex {
                if Self.isOrderedBefore(presets[currentBest], item) {
                    bestIndex = index
                }
            } else {
                bestIndex = index
            }
        }
        return bestIndex
    }

    private static func sanitized(_ loaded: [StudioSavedPreset]) -> [StudioSavedPreset] {
        var seenIDs = Set<String>()
        var unique: [StudioSavedPreset] = []
        unique.reserveCapacity(loaded.count)

        for var preset in loaded where seenIDs.insert(preset.id).inserted {
            preset.useCount = max(0, preset.useCount)
            unique.append(preset)
        }

        let pinnedIndices = unique.indices
            .filter { unique[$0].isPinned }
            .sorted { Self.isOrderedBefore(unique[$0], unique[$1]) }
        if pinnedIndices.count > maxPinned {
            for overflowIndex in pinnedIndices.dropFirst(maxPinned) {
                unique[overflowIndex].isPinned = false
            }
        }

        if unique.count > maxPresets {
            let keepOrder = unique.indices.sorted { lhs, rhs in
                let left = unique[lhs]
                let right = unique[rhs]
                if left.isPinned != right.isPinned {
                    return left.isPinned
                }
                return Self.isOrderedBefore(left, right)
            }
            let keptIndexSet = Set(keepOrder.prefix(maxPresets))
            unique = unique.enumerated().compactMap { index, preset in
                keptIndexSet.contains(index) ? preset : nil
            }
        }

        return unique
    }

    private static func isOrderedBefore(_ lhs: StudioSavedPreset, _ rhs: StudioSavedPreset) -> Bool {
        if lhs.lastUsedAt != rhs.lastUsedAt {
            return lhs.lastUsedAt > rhs.lastUsedAt
        }
        if lhs.useCount != rhs.useCount {
            return lhs.useCount > rhs.useCount
        }
        return lhs.id < rhs.id
    }
}
