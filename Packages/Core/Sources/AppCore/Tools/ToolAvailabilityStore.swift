import Foundation
import Observation

/// Curated starting sets of enabled tools for onboarding and Settings presets.
public enum ToolSetupPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case essential
    case creator
    case allTools

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .essential: "Essential"
        case .creator: "Creator & Files"
        case .allTools: "All Tools"
        }
    }

    public var summary: String {
        switch self {
        case .essential: "Media, PDF, and Privacy tools"
        case .creator: "Media, PDF, Privacy, Cleaner, and File Lab"
        case .allTools: "Enable every studio tool"
        }
    }

    public var symbol: String {
        switch self {
        case .essential: "star.fill"
        case .creator: "sparkles"
        case .allTools: "square.grid.2x2.fill"
        }
    }

    /// Tool identifiers enabled by this preset, or `nil` when every registered tool is enabled.
    public var enabledIDs: Set<String>? {
        switch self {
        case .essential: ["convert", "pdf", "metadata"]
        case .creator: ["convert", "pdf", "metadata", "cleaner", "filelab"]
        case .allTools: nil
        }
    }
}

/// Persists which modular tools are enabled or hidden while guaranteeing protected tools stay on.
@MainActor
@Observable
public final class ToolAvailabilityStore {
    public static let disabledKey = "tools.disabledIDs"

    private let defaults: UserDefaults

    public let protectedToolIDs: Set<String>
    public private(set) var disabledToolIDs: Set<String>

    public init(
        defaults: UserDefaults = .standard,
        protectedToolIDs: Set<String> = ["convert"]
    ) {
        self.defaults = defaults
        self.protectedToolIDs = protectedToolIDs
        let stored = defaults.stringArray(forKey: Self.disabledKey) ?? []
        self.disabledToolIDs = Set(stored).subtracting(protectedToolIDs)
    }

    public func isProtected(_ toolID: String) -> Bool {
        protectedToolIDs.contains(toolID)
    }

    public func isEnabled(_ toolID: String) -> Bool {
        if isProtected(toolID) {
            return true
        }
        return !disabledToolIDs.contains(toolID)
    }

    public func setEnabled(_ enabled: Bool, for toolID: String) {
        if !enabled && isProtected(toolID) {
            return
        }
        if enabled {
            disabledToolIDs.remove(toolID)
        } else {
            disabledToolIDs.insert(toolID)
        }
        persist()
    }

    public func toggle(_ toolID: String) {
        setEnabled(!isEnabled(toolID), for: toolID)
    }

    public func applyPreset(_ preset: ToolSetupPreset, allToolIDs: [String]) {
        if let enabledIDs = preset.enabledIDs {
            disabledToolIDs = Set(allToolIDs).subtracting(enabledIDs).subtracting(protectedToolIDs)
        } else {
            disabledToolIDs = []
        }
        persist()
    }

    public func visibleTools<T: Tool>(from all: [T]) -> [T] {
        all.filter { isEnabled($0.id) }
    }

    /// Re-reads disabled tool identifiers from `UserDefaults`, such as after Settings import or reset.
    public func reloadFromDefaults() {
        let stored = defaults.stringArray(forKey: Self.disabledKey) ?? []
        disabledToolIDs = Set(stored).subtracting(protectedToolIDs)
    }

    private func persist() {
        defaults.set(disabledToolIDs.sorted(), forKey: Self.disabledKey)
    }
}
