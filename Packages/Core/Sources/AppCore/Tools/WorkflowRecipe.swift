import Foundation

/// Filter category grouping multi-step workflow recipes in the Mac and iOS studios.
public enum WorkflowRecipeCategory: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case all
    case pdf
    case photosMedia
    case deliveryPrivacy

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .pdf: "PDF"
        case .photosMedia: "Photos & Media"
        case .deliveryPrivacy: "Delivery & Privacy"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: "square.grid.2x2"
        case .pdf: "doc.text"
        case .photosMedia: "photo.on.rectangle.angled"
        case .deliveryPrivacy: "shield.checkered"
        }
    }
}

/// A single composable operation in a multi-step workflow recipe.
public enum WorkflowStepKind: Codable, Equatable, Hashable, Identifiable, Sendable {
    case ocrPDF
    case compressPDF(preset: String)
    case stripMetadata
    case shrinkVideo(shortSide: Int, bitrateMbps: Int)
    case transcribeAudio
    case createCleanZip
    case mergePDFs
    case imagesToPDF
    case convertAudio(format: String)
    case normalizeAudio
    case extractPDFTablesCSV
    case splitPDFByChapters
    case addEXIFFrame
    case checksumManifest

    public var id: String {
        switch self {
        case .ocrPDF: "ocrPDF"
        case .compressPDF(let preset): "compressPDF-\(preset)"
        case .stripMetadata: "stripMetadata"
        case .shrinkVideo(let side, let mbps): "shrinkVideo-\(side)-\(mbps)"
        case .transcribeAudio: "transcribeAudio"
        case .createCleanZip: "createCleanZip"
        case .mergePDFs: "mergePDFs"
        case .imagesToPDF: "imagesToPDF"
        case .convertAudio(let format): "convertAudio-\(format.lowercased())"
        case .normalizeAudio: "normalizeAudio"
        case .extractPDFTablesCSV: "extractPDFTablesCSV"
        case .splitPDFByChapters: "splitPDFByChapters"
        case .addEXIFFrame: "addEXIFFrame"
        case .checksumManifest: "checksumManifest"
        }
    }

    public var title: String {
        switch self {
        case .ocrPDF: "OCR PDF (Searchable)"
        case .compressPDF(let preset): "Compress PDF (\(preset.capitalized))"
        case .stripMetadata: "Strip Private Metadata"
        case .shrinkVideo(let side, let mbps): "Shrink Video (\(side)p, \(mbps) Mbps)"
        case .transcribeAudio: "Transcribe Offline"
        case .createCleanZip: "Create Clean ZIP"
        case .mergePDFs: "Merge PDFs"
        case .imagesToPDF: "Images to PDF"
        case .convertAudio(let format): "Convert Audio (\(format.uppercased()))"
        case .normalizeAudio: "Normalize Audio Loudness"
        case .extractPDFTablesCSV: "Extract PDF Tables (CSV)"
        case .splitPDFByChapters: "Split PDF by Chapters"
        case .addEXIFFrame: "Add Camera EXIF Frame"
        case .checksumManifest: "Write SHA-256 Checksum Manifest"
        }
    }

    public var summary: String {
        switch self {
        case .ocrPDF:
            "Recognize text in scanned PDFs offline so pages become searchable."
        case .compressPDF(let preset):
            "Reduce PDF file size using the \(preset.capitalized) preset."
        case .stripMetadata:
            "Remove GPS coordinates, camera tags, and author details into a clean copy."
        case .shrinkVideo(let side, let mbps):
            "Downscale video to \(side)p at \(mbps) Mbps while preserving metadata."
        case .transcribeAudio:
            "Generate an offline Markdown transcript from audio or video speech."
        case .createCleanZip:
            "Bundle outputs into a .DS_Store-free ZIP archive."
        case .mergePDFs:
            "Combine multiple PDF files in order into a single document."
        case .imagesToPDF:
            "Pack photos or scans into one multi-page PDF."
        case .convertAudio(let format):
            "Convert audio or extract soundtracks to \(format.uppercased())."
        case .normalizeAudio:
            "Level peak audio loudness offline without clipping."
        case .extractPDFTablesCSV:
            "Detect tables or invoices in PDFs and write RFC-4180 CSV copies."
        case .splitPDFByChapters:
            "Split PDFs along outline bookmarks or auto-detected headings."
        case .addEXIFFrame:
            "Render clean gallery EXIF borders across image batches."
        case .checksumManifest:
            "Compute SHA-256 checksums for outputs and write a verification manifest."
        }
    }

    public var systemImage: String {
        switch self {
        case .ocrPDF: "doc.text.viewfinder"
        case .compressPDF: "arrow.down.circle"
        case .stripMetadata: "shield.checkered"
        case .shrinkVideo: "film"
        case .transcribeAudio: "waveform"
        case .createCleanZip: "archivebox"
        case .mergePDFs: "doc.on.doc"
        case .imagesToPDF: "photo.on.rectangle.angled"
        case .convertAudio: "waveform.circle"
        case .normalizeAudio: "speaker.wave.3"
        case .extractPDFTablesCSV: "tablecells.fill"
        case .splitPDFByChapters: "list.bullet.indent"
        case .addEXIFFrame: "photo.artframe"
        case .checksumManifest: "checkmark.seal.fill"
        }
    }

    /// Studio filter categories associated with this pipeline step.
    public var categories: Set<WorkflowRecipeCategory> {
        switch self {
        case .ocrPDF, .compressPDF, .mergePDFs, .extractPDFTablesCSV, .splitPDFByChapters:
            [.pdf]
        case .imagesToPDF:
            [.pdf, .photosMedia]
        case .shrinkVideo, .transcribeAudio, .convertAudio, .normalizeAudio, .addEXIFFrame:
            [.photosMedia]
        case .stripMetadata, .createCleanZip, .checksumManifest:
            [.deliveryPrivacy]
        }
    }

    public static let allTemplates: [WorkflowStepKind] = [
        .ocrPDF,
        .compressPDF(preset: "balanced"),
        .extractPDFTablesCSV,
        .splitPDFByChapters,
        .mergePDFs,
        .imagesToPDF,
        .addEXIFFrame,
        .stripMetadata,
        .shrinkVideo(shortSide: 1080, bitrateMbps: 8),
        .transcribeAudio,
        .convertAudio(format: "m4a"),
        .normalizeAudio,
        .createCleanZip,
        .checksumManifest,
    ]
}

/// Portable, shareable multi-step automation pipeline across suites.
public struct WorkflowRecipe: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var summary: String
    public var steps: [WorkflowStepKind]
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        summary: String,
        steps: [WorkflowStepKind],
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.steps = steps
        self.isBuiltIn = isBuiltIn
    }

    public var pipelineSummary: String {
        steps.map(\.title).joined(separator: " → ")
    }

    /// Deterministic `StudioSavedPreset` identifier used when pinning this recipe to Studio Home.
    public var homePresetID: String {
        "recipe.\(id.uuidString)"
    }

    /// Returns whether this recipe matches the requested filter category.
    public func matches(category: WorkflowRecipeCategory) -> Bool {
        if category == .all {
            return true
        }
        return steps.contains { $0.categories.contains(category) }
    }

    /// Converts this recipe into a `StudioSavedPreset` for quick-pinning in `StudioPresetFavoritesStore`.
    public func asSavedPreset(isPinned: Bool = true) -> StudioSavedPreset {
        StudioSavedPreset(
            id: homePresetID,
            title: name,
            subtitle: summary.isEmpty ? pipelineSummary : summary,
            toolID: "recipes",
            page: id.uuidString,
            systemImage: steps.first?.systemImage ?? "flowchart.fill",
            tint: .purple,
            parameters: ["recipeID": id.uuidString],
            isPinned: isPinned
        )
    }

    public static let builtInRecipes: [WorkflowRecipe] = [
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111101") ?? UUID(),
            name: "Client Delivery PDF",
            summary: "Make scanned PDFs searchable, shrink size, and scrub author metadata.",
            steps: [.ocrPDF, .compressPDF(preset: "balanced"), .stripMetadata],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111102") ?? UUID(),
            name: "Share-Safe iPhone Clip",
            summary: "Shrink 4K footage to 1080p and remove GPS & camera serial tags.",
            steps: [.shrinkVideo(shortSide: 1080, bitrateMbps: 8), .stripMetadata],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111103") ?? UUID(),
            name: "Clean Delivery Bundle",
            summary: "Scrub private metadata from files and pack into a .DS_Store-free ZIP.",
            steps: [.stripMetadata, .createCleanZip],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111104") ?? UUID(),
            name: "Photo Pack to PDF",
            summary: "Combine photos into one balanced PDF and scrub private EXIF metadata.",
            steps: [.imagesToPDF, .compressPDF(preset: "balanced"), .stripMetadata],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111105") ?? UUID(),
            name: "Podcast Ready Audio",
            summary: "Normalize recording loudness and export a clean audio copy ready to share.",
            steps: [.normalizeAudio, .convertAudio(format: "mp3")],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111106") ?? UUID(),
            name: "Invoice PDF → Clean CSV",
            summary: "Detect tables and invoices in PDFs offline and write RFC-4180 CSV copies.",
            steps: [.extractPDFTablesCSV],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111107") ?? UUID(),
            name: "Book PDF → Chapter Split",
            summary: "Split long PDFs into numbered chapter files from outline bookmarks or headings.",
            steps: [.splitPDFByChapters],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111108") ?? UUID(),
            name: "Photo Shoot → EXIF Gallery + Strip GPS",
            summary: "Render clean camera EXIF gallery borders across photos and scrub private GPS tags.",
            steps: [.addEXIFFrame, .stripMetadata],
            isBuiltIn: true
        ),
        WorkflowRecipe(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111109") ?? UUID(),
            name: "Client Delivery → Clean Archive + Verify",
            summary: "Scrub private metadata, pack a .DS_Store-free ZIP, and write a SHA-256 manifest.",
            steps: [.stripMetadata, .createCleanZip, .checksumManifest],
            isBuiltIn: true
        ),
    ]

    public func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decodeJSON(_ data: Data) throws -> WorkflowRecipe {
        let decoded = try JSONDecoder().decode(WorkflowRecipe.self, from: data)
        return WorkflowRecipe(
            id: decoded.id, name: decoded.name, summary: decoded.summary, steps: decoded.steps, isBuiltIn: false)
    }
}

/// Persists custom user workflow recipes alongside built-in defaults.
@MainActor
public final class RecipeStore {
    private enum Keys {
        static let custom = "recipes.customList"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func allRecipes() -> [WorkflowRecipe] {
        WorkflowRecipe.builtInRecipes + loadCustom()
    }

    public func loadCustom() -> [WorkflowRecipe] {
        guard let data = defaults.data(forKey: Keys.custom),
            let decoded = try? JSONDecoder().decode([WorkflowRecipe].self, from: data)
        else { return [] }
        return decoded
    }

    public func saveCustom(_ recipe: WorkflowRecipe) {
        var list = loadCustom()
        var copy = recipe
        copy.isBuiltIn = false
        if let idx = list.firstIndex(where: { $0.id == copy.id }) {
            list[idx] = copy
        } else {
            list.append(copy)
        }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Keys.custom)
        }
    }

    public func deleteCustom(id: UUID) {
        let filtered = loadCustom().filter { $0.id != id }
        if let data = try? JSONEncoder().encode(filtered) {
            defaults.set(data, forKey: Keys.custom)
        }
    }
}
