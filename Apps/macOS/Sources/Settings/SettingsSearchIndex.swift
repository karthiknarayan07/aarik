import Foundation
import SwiftUI

/// Sidebar categories in the macOS Studio Settings window.
enum SettingsCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case tools
    case output
    case shortcuts
    case autopilot
    case permissions
    case backupAndData

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .tools: "Tools & Modules"
        case .output: "Output & Files"
        case .shortcuts: "Shortcuts & HUDs"
        case .autopilot: "Autopilot & Clipboard"
        case .permissions: "Permissions"
        case .backupAndData: "Backup & Advanced"
        }
    }

    var subtitle: String {
        switch self {
        case .general: "Startup, appearance, media defaults, performance, and updates."
        case .tools: "Choose which studio tools appear across the sidebar and launchers."
        case .output: "Where processed files are saved and how originals are protected."
        case .shortcuts: "Global hotkeys, floating overlays, Finder actions, and menu bar."
        case .autopilot: "Watched folders and automatic clipboard image optimization."
        case .permissions: "Inspect optional macOS privacy permissions and tool usage."
        case .backupAndData: "Portable backups, declarative config, storage, and factory reset."
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .tools: "square.grid.2x2"
        case .output: "square.and.arrow.down"
        case .shortcuts: "command"
        case .autopilot: "folder.badge.gearshape"
        case .permissions: "hand.raised"
        case .backupAndData: "externaldrive.badge.timemachine"
        }
    }

    var tint: Color {
        switch self {
        case .general: .blue
        case .tools: .indigo
        case .output: .teal
        case .shortcuts: .purple
        case .autopilot: .orange
        case .permissions: .green
        case .backupAndData: .gray
        }
    }
}

/// One searchable setting entry linking a query match to its owning sidebar category.
struct SettingsSearchEntry: Identifiable, Hashable, Sendable {
    let id: String
    let category: SettingsCategory
    let title: String
    let subtitle: String
    let keywords: [String]
    let systemImage: String
}

/// In-memory search index across every preference in the macOS Settings window.
enum SettingsSearchIndex: Sendable {
    static let allEntries: [SettingsSearchEntry] = [
        // MARK: General
        SettingsSearchEntry(
            id: "general.launchAtLogin",
            category: .general,
            title: "Launch at Login",
            subtitle: "Start automatically when signing in to macOS",
            keywords: ["startup", "boot", "login items", "autostart", "background", "sign in"],
            systemImage: "power"
        ),
        SettingsSearchEntry(
            id: "general.appearance",
            category: .general,
            title: "Appearance",
            subtitle: "System, Light, or Dark studio theme",
            keywords: ["theme", "dark mode", "light mode", "color scheme", "system"],
            systemImage: "circle.lefthalf.filled"
        ),
        SettingsSearchEntry(
            id: "general.defaultPreset",
            category: .general,
            title: "Default Preset",
            subtitle: "Default video quality and size preset",
            keywords: ["video", "preset", "balanced", "quality", "smaller", "4k", "1080p"],
            systemImage: "slider.horizontal.3"
        ),
        SettingsSearchEntry(
            id: "general.defaultImages",
            category: .general,
            title: "Default Image Settings",
            subtitle: "Resolution, output format, quality slider, and Live Photos",
            keywords: ["image", "photo", "heic", "jpeg", "png", "tiff", "live photos", "quality", "resolution"],
            systemImage: "photo"
        ),
        SettingsSearchEntry(
            id: "general.autoStartQueue",
            category: .general,
            title: "Start Queue Automatically",
            subtitle: "Begin queued jobs immediately or wait for Resume",
            keywords: ["queue", "automatic", "resume", "pause", "auto start"],
            systemImage: "play.circle"
        ),
        SettingsSearchEntry(
            id: "general.speed",
            category: .general,
            title: "Performance & Speed",
            subtitle: "Balance processing speed against thermal and battery limits",
            keywords: ["speed", "performance", "thermal", "battery", "cpu", "concurrency", "quiet", "fast"],
            systemImage: "gauge.with.dots.needle.67percent"
        ),
        SettingsSearchEntry(
            id: "general.updates",
            category: .general,
            title: "Software Updates",
            subtitle: "Automatic update checks and manual update lookup",
            keywords: ["updates", "sparkle", "version", "upgrade", "automatic checks"],
            systemImage: "arrow.triangle.2.circlepath"
        ),

        // MARK: Tools & Modules
        SettingsSearchEntry(
            id: "tools.presets",
            category: .tools,
            title: "Tool Starter Presets",
            subtitle: "Switch between Essential, Creator & Files, or All Tools",
            keywords: ["starter", "essential", "creator", "all tools", "bundle", "preset", "modules"],
            systemImage: "sparkles"
        ),
        SettingsSearchEntry(
            id: "tools.visibility",
            category: .tools,
            title: "Enable or Hide Tools",
            subtitle: "Toggle individual tools without losing their saved settings",
            keywords: ["tools", "modules", "pdf", "audio", "metadata", "privacy", "cleaner", "file lab", "sidebar"],
            systemImage: "square.grid.2x2"
        ),

        // MARK: Output & Files
        SettingsSearchEntry(
            id: "output.saveLocation",
            category: .output,
            title: "Default Save Location",
            subtitle: "Save next to originals or into a chosen output folder",
            keywords: ["output", "folder", "destination", "save", "next to original", "export"],
            systemImage: "folder"
        ),
        SettingsSearchEntry(
            id: "output.keepOriginals",
            category: .output,
            title: "Keep a Copy of Originals",
            subtitle: "Back up original files before Replace moves them to Trash",
            keywords: ["originals", "backup", "replace", "trash", "safety", "copy"],
            systemImage: "doc.on.doc"
        ),

        // MARK: Shortcuts & HUDs
        SettingsSearchEntry(
            id: "shortcuts.globalLauncher",
            category: .shortcuts,
            title: "Global Quick Launcher Shortcut",
            subtitle: "Open the floating Command Palette from any app",
            keywords: ["hotkey", "global", "quick launcher", "command palette", "option space", "shortcut"],
            systemImage: "command"
        ),
        SettingsSearchEntry(
            id: "shortcuts.dropShelf",
            category: .shortcuts,
            title: "Floating Drop Shelf",
            subtitle: "Collect files across Finder windows (⇧⌘D)",
            keywords: ["drop shelf", "shelf", "floating", "drag", "drop", "overlay"],
            systemImage: "tray.and.arrow.down"
        ),
        SettingsSearchEntry(
            id: "shortcuts.instantHUD",
            category: .shortcuts,
            title: "Instant Action HUD",
            subtitle: "Run quick actions without opening the main window (⇧⌘E)",
            keywords: ["hud", "instant", "quick action", "overlay", "floating"],
            systemImage: "bolt.circle"
        ),
        SettingsSearchEntry(
            id: "shortcuts.recipes",
            category: .shortcuts,
            title: "Workflow Recipes",
            subtitle: "Open multi-step automation pipelines (⇧⌘R)",
            keywords: ["recipes", "workflow", "pipeline", "automation", "batch"],
            systemImage: "flowchart"
        ),
        SettingsSearchEntry(
            id: "shortcuts.reference",
            category: .shortcuts,
            title: "Keyboard Shortcuts Reference",
            subtitle: "Inspect every window and HUD shortcut (⌘/)",
            keywords: ["keyboard", "cheat sheet", "shortcuts", "keys"],
            systemImage: "keyboard"
        ),
        SettingsSearchEntry(
            id: "shortcuts.finder",
            category: .shortcuts,
            title: "Finder Quick Action",
            subtitle: "Add right-click actions to Finder via Shortcuts",
            keywords: ["finder", "quick action", "shortcuts", "right click", "context menu"],
            systemImage: "magnifyingglass"
        ),
        SettingsSearchEntry(
            id: "shortcuts.menuBarServices",
            category: .shortcuts,
            title: "Menu Bar, Notifications & Services",
            subtitle: "Toggle the menu bar icon and configure macOS Services",
            keywords: ["menu bar", "status item", "services", "notifications", "quick run"],
            systemImage: "menubar.rectangle"
        ),

        // MARK: Autopilot & Clipboard
        SettingsSearchEntry(
            id: "autopilot.watchedFolders",
            category: .autopilot,
            title: "Autopilot Watched Folders",
            subtitle: "Automatically queue newly added files in Desktop or Downloads",
            keywords: ["autopilot", "watched folders", "watch", "folder", "desktop", "downloads", "automatic"],
            systemImage: "folder.badge.gearshape"
        ),
        SettingsSearchEntry(
            id: "autopilot.clipboardGuard",
            category: .autopilot,
            title: "Clipboard Guard",
            subtitle: "Automatically optimize copied images and strip EXIF metadata",
            keywords: ["clipboard", "screenshots", "copied images", "strip metadata", "exif", "gps", "guard"],
            systemImage: "doc.on.clipboard"
        ),

        // MARK: Permissions
        SettingsSearchEntry(
            id: "permissions.photos",
            category: .permissions,
            title: "Photos Library Permission",
            subtitle: "Read media assets and save confirmed copies to Photos",
            keywords: ["photos", "library", "privacy", "permission", "limited", "full access"],
            systemImage: "photo.on.rectangle"
        ),
        SettingsSearchEntry(
            id: "permissions.notifications",
            category: .permissions,
            title: "Notifications Permission",
            subtitle: "Allow completion alerts for background queues and quick runs",
            keywords: ["notifications", "alerts", "banners", "privacy", "permission"],
            systemImage: "bell.badge"
        ),
        SettingsSearchEntry(
            id: "permissions.speech",
            category: .permissions,
            title: "Speech Recognition Permission",
            subtitle: "On-device transcription access for audio tools",
            keywords: ["speech", "recognition", "transcription", "audio", "dictation", "privacy"],
            systemImage: "waveform"
        ),
        SettingsSearchEntry(
            id: "permissions.watchedFolders",
            category: .permissions,
            title: "Watched Folder Access",
            subtitle: "Security-scoped access for Autopilot folders",
            keywords: ["folders", "disk", "bookmark", "autopilot", "privacy", "permission"],
            systemImage: "folder.badge.questionmark"
        ),

        // MARK: Backup & Advanced
        SettingsSearchEntry(
            id: "backup.exportImport",
            category: .backupAndData,
            title: "Export & Import Settings",
            subtitle: "Save or restore portable preferences as JSON",
            keywords: ["export", "import", "backup", "restore", "json", "migrate", "portable"],
            systemImage: "square.and.arrow.up.on.square"
        ),
        SettingsSearchEntry(
            id: "backup.declarativeConfig",
            category: .backupAndData,
            title: "Declarative Config File",
            subtitle: "Write portable preferences to your XDG settings.json file",
            keywords: ["declarative", "xdg", "config", "dotfiles", "settings.json", "chezmoi", "nix"],
            systemImage: "doc.text"
        ),
        SettingsSearchEntry(
            id: "backup.storageCaches",
            category: .backupAndData,
            title: "Storage & Temporary Caches",
            subtitle: "Inspect app data size, clear temporary caches, or reveal folder",
            keywords: ["storage", "disk", "cache", "temp", "clear", "app data", "cleanup", "staging"],
            systemImage: "internaldrive"
        ),
        SettingsSearchEntry(
            id: "backup.whatsNew",
            category: .backupAndData,
            title: "What’s New",
            subtitle: "Review recent studio highlights and release notes",
            keywords: ["whats new", "highlights", "changelog", "release notes", "features"],
            systemImage: "sparkles.rectangle.stack"
        ),
        SettingsSearchEntry(
            id: "backup.reset",
            category: .backupAndData,
            title: "Reset Preferences to Defaults",
            subtitle: "Restore all portable settings without touching your files",
            keywords: ["reset", "defaults", "factory", "clear preferences", "restore"],
            systemImage: "arrow.counterclockwise"
        ),
    ]

    /// Returns entries matching `query` using case- and diacritic-insensitive multi-token matching.
    static func search(_ query: String) -> [SettingsSearchEntry] {
        let normalizedQuery = normalize(query)
        let tokens = normalizedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }

        var scored: [(score: Int, entry: SettingsSearchEntry)] = []
        for entry in allEntries {
            let title = normalize(entry.title)
            let subtitle = normalize(entry.subtitle)
            let categoryTitle = normalize(entry.category.title)
            let keywords = entry.keywords.map(normalize)
            let haystack = ([title, subtitle, categoryTitle] + keywords).joined(separator: " ")

            guard tokens.allSatisfy({ haystack.contains($0) }) else { continue }

            var score = 0
            if title == normalizedQuery {
                score += 100
            } else if title.hasPrefix(normalizedQuery) {
                score += 60
            } else if title.contains(normalizedQuery) {
                score += 40
            }
            for token in tokens {
                if title.contains(token) {
                    score += 15
                } else if keywords.contains(where: { $0.contains(token) }) {
                    score += 8
                } else if subtitle.contains(token) || categoryTitle.contains(token) {
                    score += 4
                }
            }
            scored.append((score, entry))
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.entry.title.localizedStandardCompare(rhs.entry.title) == .orderedAscending
            }
            .map(\.entry)
    }

    private static func normalize(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}
