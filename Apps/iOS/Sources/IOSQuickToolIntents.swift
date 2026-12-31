import AppCore
import AppIntents
import Convert
import Foundation

/// Destinations exposed to Siri, Spotlight, Shortcuts, and the Action Button for one-tap tool launch.
enum QuickToolDestination: String, AppEnum {
    case media
    case pdf
    case scanDocument
    case audio
    case privacy
    case cleaner
    case fileLab

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tool"
    static let caseDisplayRepresentations: [QuickToolDestination: DisplayRepresentation] = [
        .media: DisplayRepresentation(title: "Video & Photo", subtitle: "Shrink and resize media"),
        .pdf: DisplayRepresentation(title: "PDF", subtitle: "Merge, compress, OCR and sign"),
        .scanDocument: DisplayRepresentation(title: "Scan Document", subtitle: "Capture pages to PDF"),
        .audio: DisplayRepresentation(title: "Audio", subtitle: "Transcribe, convert and trim"),
        .privacy: DisplayRepresentation(title: "Privacy", subtitle: "Scrub metadata and rename"),
        .cleaner: DisplayRepresentation(title: "Cleaner", subtitle: "Find duplicates and clutter"),
        .fileLab: DisplayRepresentation(title: "File Lab", subtitle: "Archives, QR codes and hashes"),
    ]

    /// The `(toolID, page)` pair recognized by `IOSShell` and `IOSRootView`.
    var route: (toolID: String, page: String?) {
        switch self {
        case .media: (ConvertTool.toolID, nil)
        case .pdf: ("pdf", nil)
        case .scanDocument: ("pdf", "scan")
        case .audio: ("audio", nil)
        case .privacy: ("metadata", nil)
        case .cleaner: ("cleaner", nil)
        case .fileLab: ("filelab", nil)
        }
    }

    var toolID: String { route.toolID }
    var page: String? { route.page }
}

/// Opens a specific offline tool or launches directly into the document scanner from Shortcuts, Siri, Spotlight,
/// or the iPhone Action Button.
struct OpenStudioToolIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tool"
    static let description = IntentDescription(
        "Opens a chosen offline tool or jumps straight into the document scanner.",
        categoryName: "Tools",
        searchKeywords: ["tool", "pdf", "scan", "audio", "privacy", "cleaner", "files"])
    static let supportedModes: IntentModes = .foreground

    /// Posted so an already-foregrounded `IOSShell` consumes the launch route immediately.
    static let didRequestRouteNotification = Notification.Name("OpenStudioToolIntentDidRequestRoute")

    @Parameter(title: "Tool")
    var destination: QuickToolDestination

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$destination)")
    }

    init() {}

    init(destination: QuickToolDestination) {
        self.destination = destination
    }

    func perform() async throws -> some IntentResult {
        let sharedRoute = SharedQuickLaunchRoute(toolID: destination.toolID, page: destination.page)
        try? SharedQuickLaunchStore()?.write(sharedRoute)
        NotificationCenter.default.post(
            name: Self.didRequestRouteNotification,
            object: ToolRoute(toolID: destination.toolID, page: destination.page)
        )
        return .result()
    }
}

// MARK: - Siri, Spotlight, and Action Button

/// The single `AppShortcutsProvider` for the iOS app. Combines quick tool launches, document scanning, and the
/// video-shrinking phrases so Siri, Spotlight, Shortcuts, and the Action Button stay unified.
struct StudioAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenStudioToolIntent(destination: .scanDocument),
            phrases: [
                "Scan a document with \(.applicationName)",
                "Scan document in \(.applicationName)",
            ],
            shortTitle: "Scan Document",
            systemImageName: "doc.viewfinder")
        AppShortcut(
            intent: OpenStudioToolIntent(),
            phrases: [
                "Open \(\.$destination) in \(.applicationName)",
                "Open \(\.$destination) with \(.applicationName)",
            ],
            shortTitle: "Open Tool",
            systemImageName: "square.grid.2x2")
        AppShortcut(
            intent: ShrinkVideosIntent(),
            phrases: ["Shrink videos with \(.applicationName)"],
            shortTitle: "Shrink Videos",
            systemImageName: "film.stack")
        AppShortcut(
            intent: ShrinkVideosIntent(dateRange: .lastMonth),
            phrases: [
                "Shrink my videos from last month with \(.applicationName)",
                "Shrink last month's videos with \(.applicationName)",
            ],
            shortTitle: "Shrink Last Month's Videos",
            systemImageName: "calendar")
        AppShortcut(
            intent: ShrinkVideosIntent(resolution: .uhd),
            phrases: [
                "Shrink 4K videos with \(.applicationName)",
                "Shrink my 4K videos with \(.applicationName)",
            ],
            shortTitle: "Shrink 4K Videos",
            systemImageName: "4k.tv")
    }
}
