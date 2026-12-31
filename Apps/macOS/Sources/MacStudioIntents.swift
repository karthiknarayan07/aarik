import AppIntents
import AppServices
import Convert
import Foundation

/// Tools and studio destinations exposed to macOS Shortcuts, Siri, and Spotlight.
enum MacStudioToolTarget: String, AppEnum {
    case media
    case pdf
    case organizePDF
    case privacy
    case cleaner
    case storageAudit
    case fileLab
    case imageStudio
    case devUtils
    case recipes

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tool"
    static let caseDisplayRepresentations: [MacStudioToolTarget: DisplayRepresentation] = [
        .media: DisplayRepresentation(title: "Video & Photo", subtitle: "Shrink and resize media"),
        .pdf: DisplayRepresentation(title: "PDF Tools", subtitle: "Merge, compress, OCR and sign"),
        .organizePDF: DisplayRepresentation(title: "Organize PDF", subtitle: "Reorder, rotate and extract pages"),
        .privacy: DisplayRepresentation(title: "Privacy & Files", subtitle: "Scrub metadata and rename"),
        .cleaner: DisplayRepresentation(title: "Clean & Dedupe", subtitle: "Find duplicates and clutter"),
        .storageAudit: DisplayRepresentation(title: "Storage Audit", subtitle: "Find oversized files and clutter"),
        .fileLab: DisplayRepresentation(title: "File & Dev Lab", subtitle: "Archives, QR codes and hashes"),
        .imageStudio: DisplayRepresentation(title: "Image Studio", subtitle: "Convert, resize and edit images"),
        .devUtils: DisplayRepresentation(title: "Text & Dev Utils", subtitle: "JSON, Base64, regex and diffs"),
        .recipes: DisplayRepresentation(title: "Workflow Recipes", subtitle: "Run multi-step tool pipelines"),
    ]

    /// The `(toolID, page)` destination routed through `MacShell.openTool`, or `nil` for Workflow Recipes Studio.
    var route: (toolID: String, page: String?)? {
        switch self {
        case .media: (ConvertTool.toolID, nil)
        case .pdf: ("pdf", nil)
        case .organizePDF: ("pdf", "organize")
        case .privacy: ("metadata", nil)
        case .cleaner: ("cleaner", nil)
        case .storageAudit: ("cleaner", "clutter")
        case .fileLab: ("filelab", nil)
        case .imageStudio: ("filelab", "image-studio")
        case .devUtils: ("filelab", "dev-utils")
        case .recipes: nil
        }
    }
}

/// Opens a chosen offline tool or Workflow Recipes Studio in the main window.
struct OpenMacStudioToolIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tool"
    static let description = IntentDescription(
        "Opens a chosen offline tool or launches Workflow Recipes Studio.",
        categoryName: "Tools",
        searchKeywords: ["tool", "pdf", "organize", "privacy", "cleaner", "storage", "image", "dev", "recipes"])
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Tool")
    var target: MacStudioToolTarget

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    init() {}

    init(target: MacStudioToolTarget) {
        self.target = target
    }

    func perform() async throws -> some IntentResult {
        let selected = target
        await MainActor.run {
            if let route = selected.route {
                MacShell.shared.openTool(id: route.toolID, page: route.page)
            } else {
                MacShell.shared.openRecipesStudio()
            }
        }
        return .result()
    }
}

/// Shows or hides the Spotlight-style Quick Launcher palette.
struct OpenQuickLauncherIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Quick Launcher"
    static let description = IntentDescription(
        "Shows or hides the Quick Launcher to search tools, actions, and workflow recipes.",
        categoryName: "Quick Access",
        searchKeywords: ["quick launcher", "command palette", "search", "tools", "spotlight"])
    static let supportedModes: IntentModes = .foreground

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            MacShell.shared.toggleQuickLauncher()
        }
        return .result()
    }
}

/// Shows or hides the always-on-top Floating Drop Shelf.
struct ToggleDropShelfIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Floating Drop Shelf"
    static let description = IntentDescription(
        "Shows or hides the always-on-top Floating Drop Shelf for dragging files.",
        categoryName: "Quick Access",
        searchKeywords: ["drop shelf", "floating", "shelf", "drag", "files"])
    static let supportedModes: IntentModes = .foreground

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            MacShell.shared.toggleDropShelf()
        }
        return .result()
    }
}

/// Optimizes the image currently on the macOS clipboard without opening the main window.
struct ShrinkClipboardImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Shrink Clipboard Image"
    static let description = IntentDescription(
        "Optimizes the image or screenshot currently on the clipboard offline.",
        categoryName: "Clipboard",
        searchKeywords: ["clipboard", "image", "screenshot", "shrink", "optimize", "compress"])
    static let supportedModes: IntentModes = .background

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        MacShell.shared.intentRunHandler?()
        let guardModel = MacShell.shared.clipboardGuard
        let optimized = await guardModel.optimizeCurrentClipboard(automatic: false)
        let fallback = optimized ? "Optimized clipboard image." : "No clipboard image to shrink."
        let message = guardModel.statusMessage ?? fallback
        return .result(dialog: IntentDialog(LocalizedStringResource(String.LocalizationValue(message))))
    }
}

/// Runs offline Vision OCR on the current clipboard image and copies the recognized text.
struct ExtractClipboardTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract Clipboard Text"
    static let description = IntentDescription(
        "Runs offline OCR on the current clipboard image and copies the recognized text.",
        categoryName: "Clipboard",
        searchKeywords: ["clipboard", "ocr", "text", "extract", "screenshot", "read"])
    static let supportedModes: IntentModes = .background

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        MacShell.shared.intentRunHandler?()
        let guardModel = MacShell.shared.clipboardGuard
        let extracted = await guardModel.extractTextToClipboard()
        let message = guardModel.statusMessage ?? "No text recognized in clipboard image."
        return .result(
            value: extracted ?? "",
            dialog: IntentDialog(LocalizedStringResource(String.LocalizationValue(message))))
    }
}

/// Pauses or resumes the background conversion queue on macOS.
struct ToggleQueuePauseMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Queue Pause"
    static let description = IntentDescription(
        "Pauses or resumes the background conversion queue.",
        categoryName: "Queue",
        searchKeywords: ["queue", "pause", "resume", "conversion"])
    static let supportedModes: IntentModes = .background

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let paused = await MainActor.run {
            MacShell.shared.intentRunHandler?()
            MacShell.shared.services.toggleQueuePaused()
            return MacShell.shared.services.isQueuePaused
        }
        let message = paused ? "Queue paused." : "Queue resumed."
        return .result(dialog: IntentDialog(LocalizedStringResource(String.LocalizationValue(message))))
    }
}

// MARK: - Siri, Spotlight, and Shortcuts

/// The single `AppShortcutsProvider` for the macOS app. Combines video shrinking with Quick Launcher,
/// Floating Drop Shelf, clipboard tools, and direct tool launch phrases.
struct MacStudioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ShrinkVideosIntent(),
            phrases: ["Shrink videos with \(.applicationName)"],
            shortTitle: "Shrink Videos", systemImageName: "film.stack")
        AppShortcut(
            intent: ShrinkVideosIntent(dateRange: .lastMonth),
            phrases: [
                "Shrink my videos from last month with \(.applicationName)",
                "Shrink last month's videos with \(.applicationName)",
            ],
            shortTitle: "Shrink Last Month's Videos", systemImageName: "calendar")
        AppShortcut(
            intent: ShrinkVideosIntent(resolution: .uhd),
            phrases: [
                "Shrink 4K videos with \(.applicationName)",
                "Shrink my 4K videos with \(.applicationName)",
            ],
            shortTitle: "Shrink 4K Videos", systemImageName: "4k.tv")
        AppShortcut(
            intent: OpenQuickLauncherIntent(),
            phrases: [
                "Open Quick Launcher in \(.applicationName)",
                "Show Quick Launcher in \(.applicationName)",
            ],
            shortTitle: "Quick Launcher",
            systemImageName: "command")
        AppShortcut(
            intent: ToggleDropShelfIntent(),
            phrases: [
                "Toggle Drop Shelf in \(.applicationName)",
                "Show Floating Drop Shelf in \(.applicationName)",
            ],
            shortTitle: "Floating Drop Shelf",
            systemImageName: "tray.and.arrow.down")
        AppShortcut(
            intent: ShrinkClipboardImageIntent(),
            phrases: [
                "Shrink clipboard image with \(.applicationName)",
                "Optimize clipboard image with \(.applicationName)",
            ],
            shortTitle: "Shrink Clipboard Image",
            systemImageName: "sparkles.rectangle.stack")
        AppShortcut(
            intent: ExtractClipboardTextIntent(),
            phrases: [
                "Extract clipboard text with \(.applicationName)",
                "Read text from clipboard with \(.applicationName)",
            ],
            shortTitle: "Extract Clipboard Text",
            systemImageName: "text.viewfinder")
        AppShortcut(
            intent: OpenMacStudioToolIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
                "Open \(\.$target) with \(.applicationName)",
            ],
            shortTitle: "Open Tool",
            systemImageName: "square.grid.2x2")
    }
}
