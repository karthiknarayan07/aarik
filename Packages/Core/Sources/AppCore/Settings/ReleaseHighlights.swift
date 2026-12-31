import Foundation

/// A single highlight entry displayed in the release highlights sheet after an update.
public struct ReleaseHighlightItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let systemImage: String
    public let tint: SidebarTint

    public init(id: String, title: String, summary: String, systemImage: String, tint: SidebarTint) {
        self.id = id
        self.title = title
        self.summary = summary
        self.systemImage = systemImage
        self.tint = tint
    }
}

/// Curated, brand-neutral catalog of major feature highlights for the current release.
public enum ReleaseHighlightsCatalog: Sendable {
    public static let currentHighlights: [ReleaseHighlightItem] = [
        ReleaseHighlightItem(
            id: "control-center-quick-launcher",
            title: "Control Center Hub & Global Quick Launcher",
            summary:
                "Jump to any tool from the redesigned menu bar hub or summon the floating Quick Launcher "
                + "from any app using a customizable global shortcut.",
            systemImage: "command.square",
            tint: .indigo
        ),
        ReleaseHighlightItem(
            id: "dropover-shelf-instant-hud",
            title: "Dropover Staging Shelf & Instant HUD",
            summary:
                "Stage files in the floating Drop Shelf and trigger 1-click actions or Workflow Recipes "
                + "from the Instant Action HUD without opening the main window.",
            systemImage: "tray.and.arrow.down",
            tint: .orange
        ),
        ReleaseHighlightItem(
            id: "visual-pdf-organizer-compare",
            title: "Visual PDF Organizer & Compare",
            summary:
                "Reorder, rotate, and extract PDF pages on a visual thumbnail grid, or run offline "
                + "side-by-side PDF text diffs with Markdown export.",
            systemImage: "doc.text.magnifyingglass",
            tint: .red
        ),
        ReleaseHighlightItem(
            id: "screenshot-studio-batch-resize",
            title: "Screenshot Studio & Batch Resize",
            summary:
                "Remove backgrounds offline, frame screenshots with gradients and shadows, redact "
                + "sensitive regions, and batch resize or crop images with presets.",
            systemImage: "photo.on.rectangle.angled",
            tint: .purple
        ),
        ReleaseHighlightItem(
            id: "storage-breakdown-folder-diff",
            title: "Visual Storage Breakdown & Folder Diff",
            summary:
                "Inspect disk usage by file category and top subfolders, and compare folders with "
                + "SHA-256 verification and safe Trash-only cleanup.",
            systemImage: "chart.bar.xaxis",
            tint: .teal
        ),
        ReleaseHighlightItem(
            id: "modular-tools-portable-settings",
            title: "Modular Tools & Portable Settings Backup",
            summary:
                "Toggle optional tools on or off, export and restore portable preferences as JSON, "
                + "or sync settings automatically from a declarative config file.",
            systemImage: "slider.horizontal.3",
            tint: .blue
        ),
    ]
}

/// Tracks which app version's release highlights the user has seen on this machine.
@MainActor
public final class ReleaseHighlightsTracker {
    public nonisolated static let seenVersionKey = "app.lastSeenHighlightsVersion"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var lastSeenVersion: String? {
        get { defaults.string(forKey: Self.seenVersionKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: Self.seenVersionKey)
            } else {
                defaults.removeObject(forKey: Self.seenVersionKey)
            }
        }
    }

    /// Returns `true` when an existing user launches a newer version; fresh installs record silently and return
    /// `false`.
    public func shouldPresentOnLaunch(currentVersion: String) -> Bool {
        let trimmed = currentVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let seen = lastSeenVersion, !seen.isEmpty else {
            markSeen(version: trimmed)
            return false
        }
        return seen != trimmed
    }

    /// Records `version` as seen so release highlights do not present again until the next update.
    public func markSeen(version: String) {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        defaults.set(trimmed, forKey: Self.seenVersionKey)
    }
}
