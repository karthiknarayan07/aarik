import AppCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Offline tool module for finding exact duplicates, similar burst photos, and oversized clutter files.
public struct CleanerTool: Tool {
    public init() {}

    public let id = "cleaner"
    public let title = "Clean & Dedupe"
    public let systemImage = "sparkles.rectangle.stack.fill"

    public func accepts(_ input: MediaInput) -> Bool {
        switch input {
        case .file, .photosAsset:
            return true
        }
    }
}

/// Actions inside the Clean & Dedupe tool.
public enum CleanerAction: String, CaseIterable, Identifiable, Sendable {
    case duplicates
    case clutter
    case photosAudit
    case photosDeepHygiene
    case folderDiff
    case organizeFolder

    /// Alias for `.clutter` (Storage Audit) used by launchpad and storage-audit callers.
    public static var storageAudit: CleanerAction { .clutter }

    /// Resolves a route page identifier, supporting both raw values and the `"storageAudit"` alias.
    public static func from(page: String) -> CleanerAction? {
        if let action = CleanerAction(rawValue: page) {
            return action
        }
        if page == "storageAudit" {
            return .clutter
        }
        return nil
    }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .duplicates: "Duplicates & Bursts"
        case .clutter: "Storage Audit"
        case .photosAudit: "Photos Library Audit"
        case .photosDeepHygiene: "Photos Deep Hygiene"
        case .folderDiff: "Compare Folders"
        case .organizeFolder: "Smart Organizer"
        }
    }

    public var systemImage: String {
        switch self {
        case .duplicates: "square.on.square.fill"
        case .clutter: "externaldrive.badge.minus"
        case .photosAudit: "photo.stack.fill"
        case .photosDeepHygiene: "camera.metering.spot"
        case .folderDiff: "folder.badge.questionmark"
        case .organizeFolder: "folder.badge.gearshape"
        }
    }

    public var tint: SidebarTint {
        switch self {
        case .duplicates: .pink
        case .clutter: .orange
        case .photosAudit: .blue
        case .photosDeepHygiene: .purple
        case .folderDiff: .teal
        case .organizeFolder: .indigo
        }
    }

    public var color: Color {
        switch tint {
        case .pink: .pink
        case .orange: .orange
        case .blue: .blue
        case .green: .green
        case .red: .red
        case .purple: .purple
        case .teal: .teal
        case .indigo: .indigo
        case .yellow: .yellow
        case .gray: .gray
        }
    }

    public var summary: String {
        switch self {
        case .duplicates: "Find exact copies and visually similar burst shots, keeping the sharpest high-res pick"
        case .clutter: "Visualize folder space by file type, spot biggest subfolders, and clear large clutter"
        case .photosAudit: "Audit 4K videos, Live Photo video bloat, and RAW photos without downloading from iCloud"
        case .photosDeepHygiene: "Detect blurry shots, dark pocket photos, and old screenshots offline"
        case .folderDiff: "Spot missing, changed, and identical files across two folders"
        case .organizeFolder: "Sort messy folders by type, date, or size with dry-run preview and 1-click Undo"
        }
    }

    public var sidebarPage: ExtraToolPage {
        ExtraToolPage(id: id, title: title, systemImage: systemImage, tint: tint)
    }
}

/// Matching strictness for Vision visual similarity clustering.
public enum SimilaritySensitivity: String, CaseIterable, Identifiable, Codable, Sendable {
    case exactOnly
    case strict
    case balanced
    case broad

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .exactOnly: "Exact Files Only"
        case .strict: "Strict Visual"
        case .balanced: "Burst & Similar"
        case .broad: "Broad Visual"
        }
    }

    /// Maximum Vision feature-print distance considered similar (lower = stricter).
    public var maxFeatureDistance: Float {
        switch self {
        case .exactOnly: 0
        case .strict: 0.35
        case .balanced: 0.58
        case .broad: 0.80
        }
    }

    var maxPerceptualHammingDistance: Int {
        switch self {
        case .exactOnly: 0
        case .strict: 4
        case .balanced: 10
        case .broad: 16
        }
    }
}
