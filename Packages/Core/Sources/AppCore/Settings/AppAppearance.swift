import Foundation
import SwiftUI

/// User-selected app appearance preference shared across macOS and iOS shells.
public enum AppAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    public static let defaultsKey = "app.appearance"
    public static let fallback: AppAppearance = .system

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    public var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }

    /// Converts an untrusted or persisted raw string into a valid appearance, falling back to `.system`.
    public static func sanitized(_ raw: String?) -> AppAppearance {
        guard
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            let appearance = AppAppearance(rawValue: trimmed)
        else {
            return fallback
        }
        return appearance
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
