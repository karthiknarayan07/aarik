import CoreGraphics
import Foundation

/// User preference for translucent glass surfaces, automatically disabled when Reduce Transparency is active.
public enum LiquidGlassPreference: Sendable {
    public static let defaultsKey = "ui.liquidGlassEnabled"

    /// Returns whether glass styling should be active for the current defaults and accessibility setting.
    public static func isEnabled(in defaults: UserDefaults = .standard, reduceTransparency: Bool = false) -> Bool {
        if reduceTransparency {
            return false
        }
        return defaults.object(forKey: defaultsKey) as? Bool ?? true
    }

    /// Persists the user's explicit glass styling preference.
    public static func setEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: defaultsKey)
    }
}

/// Shared surface geometry and spacing tokens used across macOS and iOS shells.
public enum AppDesignTokens: Sendable {
    public static let cardCornerRadius: CGFloat = 14
    public static let panelCornerRadius: CGFloat = 16
    public static let tileCornerRadius: CGFloat = 10
    public static let compactSpacing: CGFloat = 8
    public static let sectionSpacing: CGFloat = 16
    public static let hairlineOpacity: Double = 0.14
}
