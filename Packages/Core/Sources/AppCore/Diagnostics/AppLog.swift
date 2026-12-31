import Foundation
import os

/// Unified, brand-neutral `os.Logger` factory sharing a single resolved subsystem.
public enum AppLog: Sendable {
    public static let subsystem: String = {
        let raw = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return raw
        }
        return "studio.offline.app"
    }()

    /// Returns a logger scoped to `subsystem` for the given category.
    public static func logger(category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }

    public static let queue = logger(category: "queue")
    public static let settings = logger(category: "settings")
    public static let hotkey = logger(category: "hotkey")
    public static let updater = logger(category: "updater")
    public static let permissions = logger(category: "permissions")
    public static let migration = logger(category: "migration")
    public static let overlay = logger(category: "overlay")
    public static let diagnostics = logger(category: "diagnostics")
    public static let scripting = logger(category: "scripting")
}
