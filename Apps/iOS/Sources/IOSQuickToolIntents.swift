import AppCore
import AppIntents
import Convert
import Foundation

/// Destinations exposed to Siri, Spotlight, Shortcuts, and the Action Button for one-tap tool launch.
enum QuickToolDestination: String, AppEnum {
    case media
    case pdf
    case scanDocument
    case extractPDFTables
    case editPDFOutline
    case audio
    case privacy
    case cleaner
    case fileLab
    case exifFrameWatermark
    case archivePeek

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tool"
    static let caseDisplayRepresentations: [QuickToolDestination: DisplayRepresentation] = [
        .media: DisplayRepresentation(title: "Video & Photo", subtitle: "Shrink and resize media"),
        .pdf: DisplayRepresentation(title: "PDF", subtitle: "Merge, compress, OCR and sign"),
        .scanDocument: DisplayRepresentation(title: "Scan Document", subtitle: "Capture pages to PDF"),
        .extractPDFTables: DisplayRepresentation(
            title: "Extract PDF Tables",
            subtitle: "Export PDF tables and invoices to CSV or Markdown"
        ),
        .editPDFOutline: DisplayRepresentation(
            title: "Edit PDF Outline",
            subtitle: "Edit PDF bookmarks, chapters and headings"
        ),
        .audio: DisplayRepresentation(title: "Audio", subtitle: "Transcribe, convert and trim"),
        .privacy: DisplayRepresentation(title: "Privacy", subtitle: "Scrub metadata and rename"),
        .cleaner: DisplayRepresentation(title: "Cleaner", subtitle: "Find duplicates and clutter"),
        .fileLab: DisplayRepresentation(title: "File Lab", subtitle: "Archives, QR codes and hashes"),
        .exifFrameWatermark: DisplayRepresentation(
            title: "EXIF Frame & Watermark",
            subtitle: "Gallery EXIF frames and batch watermarks"
        ),
        .archivePeek: DisplayRepresentation(
            title: "Peek Inside ZIP Archive",
            subtitle: "Inspect and selectively unpack ZIP archives"
        ),
    ]

    /// The `(toolID, page)` pair recognized by `IOSShell` and `IOSRootView`.
    var route: (toolID: String, page: String?) {
        switch self {
        case .media: (ConvertTool.toolID, nil)
        case .pdf: ("pdf", nil)
        case .scanDocument: ("pdf", "scan")
        case .extractPDFTables: ("pdf", "extractTables")
        case .editPDFOutline: ("pdf", "outlineEditor")
        case .audio: ("audio", nil)
        case .privacy: ("metadata", nil)
        case .cleaner: ("cleaner", nil)
        case .fileLab: ("filelab", nil)
        case .exifFrameWatermark: ("filelab", "watermark-frame")
        case .archivePeek: ("filelab", "archive-peek")
        }
    }

    var toolID: String { route.toolID }
    var page: String? { route.page }
}

private enum StudioQuickLaunchDispatcher {
    static func dispatch(toolID: String, page: String?) {
        let sharedRoute = SharedQuickLaunchRoute(toolID: toolID, page: page)
        try? SharedQuickLaunchStore()?.write(sharedRoute)
        NotificationCenter.default.post(
            name: OpenStudioToolIntent.didRequestRouteNotification,
            object: ToolRoute(toolID: toolID, page: page)
        )
    }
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
        StudioQuickLaunchDispatcher.dispatch(toolID: destination.toolID, page: destination.page)
        return .result()
    }
}

/// Launches directly into offline PDF table and invoice extraction (`pdf/extractTables`).
struct ExtractPDFTablesIntent: AppIntent {
    static let title: LocalizedStringResource = "Extract PDF Tables"
    static let description = IntentDescription(
        "Opens PDF table extraction to export invoices and tables to CSV, TSV, JSON, or Markdown offline.",
        categoryName: "PDF",
        searchKeywords: ["pdf", "table", "tables", "invoice", "csv", "excel", "extract"])
    static let supportedModes: IntentModes = .foreground

    init() {}

    func perform() async throws -> some IntentResult {
        StudioQuickLaunchDispatcher.dispatch(toolID: "pdf", page: "extractTables")
        return .result()
    }
}

/// Launches directly into the offline PDF bookmark and chapter outline editor (`pdf/outlineEditor`).
struct EditPDFOutlineIntent: AppIntent {
    static let title: LocalizedStringResource = "Edit PDF Outline"
    static let description = IntentDescription(
        "Opens the PDF bookmark and chapter outline editor to inspect headings or split by chapter offline.",
        categoryName: "PDF",
        searchKeywords: ["pdf", "outline", "bookmark", "bookmarks", "chapter", "toc", "headings"])
    static let supportedModes: IntentModes = .foreground

    init() {}

    func perform() async throws -> some IntentResult {
        StudioQuickLaunchDispatcher.dispatch(toolID: "pdf", page: "outlineEditor")
        return .result()
    }
}

/// Launches directly into offline EXIF gallery framing and batch watermarking (`filelab/watermark-frame`).
struct EXIFFrameWatermarkIntent: AppIntent {
    static let title: LocalizedStringResource = "EXIF Frame & Watermark"
    static let description = IntentDescription(
        "Opens gallery EXIF camera framing, Polaroid borders, and tiled photo watermarks offline.",
        categoryName: "Photos",
        searchKeywords: ["exif", "polaroid", "frame", "watermark", "gallery", "photo", "camera"])
    static let supportedModes: IntentModes = .foreground

    init() {}

    func perform() async throws -> some IntentResult {
        StudioQuickLaunchDispatcher.dispatch(toolID: "filelab", page: "watermark-frame")
        return .result()
    }
}

/// Launches directly into offline ZIP archive inspection and selective extraction (`filelab/archive-peek`).
struct ArchivePeekIntent: AppIntent {
    static let title: LocalizedStringResource = "Peek Inside ZIP Archive"
    static let description = IntentDescription(
        "Opens Archive Peek to inspect ZIP archive contents safely and extract selected files offline.",
        categoryName: "Files",
        searchKeywords: ["zip", "archive", "peek", "inspect", "extract", "unpack"])
    static let supportedModes: IntentModes = .foreground

    init() {}

    func perform() async throws -> some IntentResult {
        StudioQuickLaunchDispatcher.dispatch(toolID: "filelab", page: "archive-peek")
        return .result()
    }
}

// MARK: - Siri, Spotlight, and Action Button

/// The single `AppShortcutsProvider` for the iOS app. Combines quick tool launches, document scanning, Wave 16
/// power tools, and video-shrinking phrases so Siri, Spotlight, Shortcuts, and the Action Button stay unified.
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
            intent: ExtractPDFTablesIntent(),
            phrases: [
                "Extract PDF tables with \(.applicationName)",
                "Extract tables from PDF in \(.applicationName)",
            ],
            shortTitle: "Extract PDF Tables",
            systemImageName: "tablecells.fill")
        AppShortcut(
            intent: EditPDFOutlineIntent(),
            phrases: [
                "Edit PDF outline with \(.applicationName)",
                "Edit PDF bookmarks in \(.applicationName)",
            ],
            shortTitle: "Edit PDF Outline",
            systemImageName: "list.bullet.indent")
        AppShortcut(
            intent: EXIFFrameWatermarkIntent(),
            phrases: [
                "Add EXIF frame with \(.applicationName)",
                "Watermark photos in \(.applicationName)",
            ],
            shortTitle: "EXIF Frame & Watermark",
            systemImageName: "photo.artframe")
        AppShortcut(
            intent: ArchivePeekIntent(),
            phrases: [
                "Peek inside ZIP archive with \(.applicationName)",
                "Inspect ZIP archive in \(.applicationName)",
            ],
            shortTitle: "Peek Inside ZIP Archive",
            systemImageName: "doc.zipper")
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
