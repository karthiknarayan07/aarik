import Foundation

/// Logical grouping for studio-wide keyboard shortcuts.
public enum StudioShortcutCategory: String, CaseIterable, Identifiable, Sendable {
    case global
    case navigation
    case queue
    case workflows
    case app

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .global: "Quick Access"
        case .navigation: "Navigation"
        case .queue: "Queue"
        case .workflows: "Workflows"
        case .app: "App"
        }
    }
}

/// Platform availability for a studio shortcut descriptor.
public enum StudioShortcutPlatform: String, Equatable, Hashable, Sendable {
    case macOS
    case iOS
    case both
}

/// Single source of truth describing one studio keyboard shortcut across macOS and iOS.
public struct StudioShortcutDescriptor: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let category: StudioShortcutCategory
    public let title: String
    public let detail: String
    public let keyDisplay: String
    public let keyCharacter: String
    public let platform: StudioShortcutPlatform

    public init(
        id: String,
        category: StudioShortcutCategory,
        title: String,
        detail: String,
        keyDisplay: String,
        keyCharacter: String,
        platform: StudioShortcutPlatform
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.detail = detail
        self.keyDisplay = keyDisplay
        self.keyCharacter = keyCharacter
        self.platform = platform
    }
}

/// Registry of cross-platform studio keyboard shortcuts used by menus, reference sheets, and hardware keyboards.
public enum StudioShortcutRegistry: Sendable {
    public static let all: [StudioShortcutDescriptor] = [
        StudioShortcutDescriptor(
            id: "global.quickLauncher",
            category: .global,
            title: "Quick Launcher",
            detail: "Search every tool, action, and workflow recipe",
            keyDisplay: "⌘K",
            keyCharacter: "k",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "global.dropShelf",
            category: .global,
            title: "Floating Drop Shelf",
            detail: "Collect files across Finder windows and run actions",
            keyDisplay: "⇧⌘D",
            keyCharacter: "d",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "global.instantActionHUD",
            category: .global,
            title: "Instant Action HUD",
            detail: "Run quick file actions without opening the main window",
            keyDisplay: "⇧⌘E",
            keyCharacter: "e",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "global.smartPaste",
            category: .global,
            title: "Smart Paste",
            detail: "Classify and route clipboard files, images, or text",
            keyDisplay: "⇧⌘V",
            keyCharacter: "v",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "global.quickImport",
            category: .global,
            title: "Quick Import",
            detail: "Choose files from the Files browser into the active tool",
            keyDisplay: "⌘O",
            keyCharacter: "o",
            platform: .iOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.toggleSidebar",
            category: .navigation,
            title: "Show or Hide Sidebar",
            detail: "Toggle the tool navigation sidebar",
            keyDisplay: "⌃⌘S",
            keyCharacter: "s",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.toggleInspector",
            category: .navigation,
            title: "Show or Hide Inspector",
            detail: "Toggle tool options and item details",
            keyDisplay: "⌥⌘I",
            keyCharacter: "i",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.back",
            category: .navigation,
            title: "Back",
            detail: "Return to the previous studio tool or page",
            keyDisplay: "⌘[",
            keyCharacter: "[",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.forward",
            category: .navigation,
            title: "Forward",
            detail: "Step forward to the next tool in navigation history",
            keyDisplay: "⌘]",
            keyCharacter: "]",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.switchSuite",
            category: .navigation,
            title: "Switch Studio Suite",
            detail: "Jump directly to Studio Home or any enabled studio suite",
            keyDisplay: "⌥⌘1–7",
            keyCharacter: "1",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.newToolTab",
            category: .navigation,
            title: "New Tool Tab",
            detail: "Open a new tool tab in the workbench via the Quick Launcher",
            keyDisplay: "⌘T",
            keyCharacter: "t",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.reopenClosedTab",
            category: .navigation,
            title: "Reopen Closed Tab",
            detail: "Restore the most recently closed workbench tab",
            keyDisplay: "⇧⌘T",
            keyCharacter: "t",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.closeTab",
            category: .navigation,
            title: "Close Tab",
            detail: "Close the currently active workbench tab",
            keyDisplay: "⌘W",
            keyCharacter: "w",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.jumpToTab",
            category: .navigation,
            title: "Jump to Tab",
            detail: "Switch directly to open tab 1–8, or press ⌘9 for the last tab",
            keyDisplay: "⌘1–9",
            keyCharacter: "1",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.nextTab",
            category: .navigation,
            title: "Next Tab",
            detail: "Switch to the next open tab in the workbench strip",
            keyDisplay: "⌃Tab",
            keyCharacter: "\t",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.sessionOutputsTray",
            category: .navigation,
            title: "Session Outputs Tray",
            detail: "Show or hide the bottom tray of recent session outputs",
            keyDisplay: "⇧⌘O",
            keyCharacter: "o",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.tabHome",
            category: .navigation,
            title: "Home Tab",
            detail: "Jump to the studio overview tab",
            keyDisplay: "⌘1",
            keyCharacter: "1",
            platform: .iOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.tabBrowse",
            category: .navigation,
            title: "Browse Tab",
            detail: "Jump to the tools catalog tab",
            keyDisplay: "⌘2",
            keyCharacter: "2",
            platform: .iOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.tabAsk",
            category: .navigation,
            title: "Ask Tab",
            detail: "Jump to the offline assistant tab",
            keyDisplay: "⌘3",
            keyCharacter: "3",
            platform: .iOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.tabSearch",
            category: .navigation,
            title: "Search Tab",
            detail: "Jump to the studio search tab",
            keyDisplay: "⌘4",
            keyCharacter: "4",
            platform: .iOS
        ),
        StudioShortcutDescriptor(
            id: "navigation.search",
            category: .navigation,
            title: "Search",
            detail: "Focus search across tools and recent items",
            keyDisplay: "⌘F",
            keyCharacter: "f",
            platform: .iOS
        ),
        StudioShortcutDescriptor(
            id: "queue.pauseOrResume",
            category: .queue,
            title: "Pause or Resume Queue",
            detail: "Pause active processing or resume queued work",
            keyDisplay: "⌥⌘P",
            keyCharacter: "p",
            platform: .both
        ),
        StudioShortcutDescriptor(
            id: "workflows.recipesStudio",
            category: .workflows,
            title: "Workflow Recipes",
            detail: "Create, edit, and run multi-step pipelines",
            keyDisplay: "⇧⌘R",
            keyCharacter: "r",
            platform: .macOS
        ),
        StudioShortcutDescriptor(
            id: "app.settings",
            category: .app,
            title: "Settings",
            detail: "Configure defaults, appearance, and shortcuts",
            keyDisplay: "⌘,",
            keyCharacter: ",",
            platform: .both
        ),
        StudioShortcutDescriptor(
            id: "app.keyboardShortcuts",
            category: .app,
            title: "Keyboard Shortcuts",
            detail: "Show the keyboard shortcut reference",
            keyDisplay: "⌘/",
            keyCharacter: "/",
            platform: .both
        ),
    ]

    /// Returns shortcuts applicable to the requested platform (including `.both` entries).
    public static func shortcuts(for platform: StudioShortcutPlatform) -> [StudioShortcutDescriptor] {
        switch platform {
        case .macOS:
            all.filter { $0.platform == .macOS || $0.platform == .both }
        case .iOS:
            all.filter { $0.platform == .iOS || $0.platform == .both }
        case .both:
            all
        }
    }

    /// Returns shortcuts grouped in `StudioShortcutCategory.allCases` order, omitting empty categories.
    public static func grouped(
        for platform: StudioShortcutPlatform
    ) -> [(category: StudioShortcutCategory, items: [StudioShortcutDescriptor])] {
        let matching = shortcuts(for: platform)
        return StudioShortcutCategory.allCases.compactMap { category in
            let items = matching.filter { $0.category == category }
            return items.isEmpty ? nil : (category: category, items: items)
        }
    }
}
