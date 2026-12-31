import CoreGraphics
import Foundation
import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// Controls spacing, padding, and card density across studio workspaces.
public enum StudioDensity: String, CaseIterable, Identifiable, Codable, Sendable {
    case comfortable
    case compact

    public static let defaultsKey = "ui.studioDensity"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .comfortable: "Comfortable"
        case .compact: "Compact"
        }
    }

    public var summary: String {
        switch self {
        case .comfortable: "Generous breathing room for focused visual workflows."
        case .compact: "Tighter spacing to show more files and controls at once."
        }
    }

    /// Converts an untrusted or persisted raw string into a valid density, falling back to `.comfortable`.
    public static func sanitized(_ raw: String?) -> StudioDensity {
        guard
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            let density = StudioDensity(rawValue: trimmed)
        else {
            return .comfortable
        }
        return density
    }

    /// Reads the persisted studio density from defaults, falling back to `.comfortable`.
    public static func current(in defaults: UserDefaults = .standard) -> StudioDensity {
        sanitized(defaults.string(forKey: defaultsKey))
    }

    /// Persists the chosen studio density in defaults.
    public static func save(_ density: StudioDensity, in defaults: UserDefaults = .standard) {
        defaults.set(density.rawValue, forKey: defaultsKey)
    }

    public var cardPadding: CGFloat {
        switch self {
        case .comfortable: 16
        case .compact: 11
        }
    }

    public var sectionSpacing: CGFloat {
        switch self {
        case .comfortable: 18
        case .compact: 12
        }
    }

    public var gridSpacing: CGFloat {
        switch self {
        case .comfortable: 14
        case .compact: 10
        }
    }

    public var rowVerticalPadding: CGFloat {
        switch self {
        case .comfortable: 8
        case .compact: 4
        }
    }

    public var cardCornerRadius: CGFloat {
        switch self {
        case .comfortable: 16
        case .compact: 12
        }
    }

    public var heroMinHeight: CGFloat {
        switch self {
        case .comfortable: 140
        case .compact: 106
        }
    }
}

extension EnvironmentValues {
    @Entry public var studioDensity: StudioDensity = .comfortable
}

/// Tactile feedback helpers for interactive studio controls on iOS; no-op on macOS.
public enum StudioHaptics: Sendable {
    /// Emits a subtle selection change tick on iOS.
    @MainActor
    public static func selection() {
        #if os(iOS)
            let generator = UISelectionFeedbackGenerator()
            generator.selectionChanged()
        #endif
    }

    /// Emits a light impact tap on iOS.
    @MainActor
    public static func lightImpact() {
        #if os(iOS)
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
        #endif
    }

    /// Emits a success notification haptic on iOS.
    @MainActor
    public static func success() {
        #if os(iOS)
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
        #endif
    }
}
