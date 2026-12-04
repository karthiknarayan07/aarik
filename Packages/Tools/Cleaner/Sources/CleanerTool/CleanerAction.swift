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

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .duplicates: "Duplicates & Bursts"
        case .clutter: "Large & Clutter"
        case .photosAudit: "Photos Library Audit"
        }
    }

    public var systemImage: String {
        switch self {
        case .duplicates: "square.on.square.fill"
        case .clutter: "externaldrive.badge.minus"
        case .photosAudit: "photo.stack.fill"
        }
    }

    public var tint: SidebarTint {
        switch self {
        case .duplicates: .pink
        case .clutter: .orange
        case .photosAudit: .blue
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
        case .clutter: "Spot large files, old screen recordings, and forgotten screenshots"
        case .photosAudit: "Audit 4K videos, Live Photo video bloat, and RAW photos without downloading from iCloud"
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
