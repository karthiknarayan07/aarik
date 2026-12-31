import AppCore
import AppKit
import Foundation
import Observation
import ServiceManagement

/// Current registration state of the app's Launch at Login item.
enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case off
    case needsApproval
    case unstableLocation
}

/// Manages macOS Launch at Login registration via `SMAppService.mainApp` off the main actor.
@MainActor
@Observable
final class LaunchAtLoginManager {
    static let wantedDefaultsKey = "app.launchAtLoginWanted"

    private(set) var status: LaunchAtLoginStatus = .off
    private(set) var isBusy = false
    private(set) var errorMessage: String?

    var isEnabled: Bool { status == .enabled }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var hasRepairedAtStartup = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Queries `SMAppService.mainApp.status` off the main actor and updates `status`.
    func refresh() {
        Task { [weak self] in
            let nextStatus = await Task.detached(priority: .utility) { () -> LaunchAtLoginStatus in
                let raw = Self.queryRawStatus()
                return Self.mapStatus(raw, isUnstable: Self.isUnstableLocation())
            }.value
            guard let self else { return }
            self.status = nextStatus
            if nextStatus == .enabled {
                self.errorMessage = nil
            }
        }
    }

    /// Enables or disables Launch at Login, guarding against unstable bundle locations and syncing intent.
    func setEnabled(_ enabled: Bool) {
        guard !isBusy else { return }
        errorMessage = nil

        if enabled && Self.isUnstableLocation() {
            status = .unstableLocation
            defaults.set(false, forKey: Self.wantedDefaultsKey)
            errorMessage =
                "Move \(AppInfo.displayName) to your Applications folder before turning on Launch at Login."
            return
        }

        isBusy = true
        defaults.set(enabled, forKey: Self.wantedDefaultsKey)

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> ActionOutcome in
                do {
                    if enabled {
                        try Self.registerMainApp()
                    } else {
                        try Self.unregisterMainApp()
                    }
                    return ActionOutcome(rawStatus: Self.queryRawStatus(), errorDescription: nil)
                } catch {
                    return ActionOutcome(
                        rawStatus: Self.queryRawStatus(),
                        errorDescription: error.localizedDescription
                    )
                }
            }.value
            guard let self else { return }
            self.apply(outcome, requestedEnabled: enabled)
        }
    }

    /// Reconciles stored Launch at Login intent with system registration once at app startup.
    func repairAtStartup() {
        guard !hasRepairedAtStartup else { return }
        hasRepairedAtStartup = true
        let wanted = defaults.bool(forKey: Self.wantedDefaultsKey)

        Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) { () -> StartupRepairOutcome in
                let unstable = Self.isUnstableLocation()
                var raw = Self.queryRawStatus()
                var syncedWanted = wanted

                if raw == .enabled {
                    syncedWanted = true
                } else if wanted, !unstable, raw == .notRegistered {
                    try? Self.registerMainApp()
                    raw = Self.queryRawStatus()
                }

                return StartupRepairOutcome(
                    status: Self.mapStatus(raw, isUnstable: unstable),
                    wanted: syncedWanted
                )
            }.value
            guard let self else { return }
            self.defaults.set(outcome.wanted, forKey: Self.wantedDefaultsKey)
            self.status = outcome.status
        }
    }

    /// Opens macOS Login Items in System Settings so the user can review or approve the entry.
    func openLoginItemsSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func apply(_ outcome: ActionOutcome, requestedEnabled: Bool) {
        isBusy = false
        let mapped = Self.mapStatus(outcome.rawStatus, isUnstable: Self.isUnstableLocation())
        status = mapped

        if requestedEnabled {
            switch mapped {
            case .enabled:
                defaults.set(true, forKey: Self.wantedDefaultsKey)
                errorMessage = nil
            case .needsApproval:
                defaults.set(false, forKey: Self.wantedDefaultsKey)
                errorMessage =
                    "Approval is needed in System Settings → General → Login Items for \(AppInfo.displayName)."
            case .off, .unstableLocation:
                defaults.set(false, forKey: Self.wantedDefaultsKey)
                errorMessage = outcome.errorDescription ?? "Could not turn on Launch at Login."
            }
        } else {
            switch mapped {
            case .off, .unstableLocation:
                defaults.set(false, forKey: Self.wantedDefaultsKey)
                errorMessage = nil
            case .enabled:
                defaults.set(true, forKey: Self.wantedDefaultsKey)
                errorMessage = outcome.errorDescription ?? "Could not turn off Launch at Login."
            case .needsApproval:
                defaults.set(false, forKey: Self.wantedDefaultsKey)
                errorMessage = outcome.errorDescription ?? "Could not turn off Launch at Login."
            }
        }
    }

    private nonisolated static func isUnstableLocation(bundlePath: String = Bundle.main.bundlePath) -> Bool {
        bundlePath.hasPrefix("/Volumes/")
            || bundlePath.contains("/Downloads/")
            || bundlePath.contains("AppTranslocation")
    }

    private nonisolated static func queryRawStatus() -> RawServiceStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notRegistered: .notRegistered
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }

    private nonisolated static func registerMainApp() throws {
        try SMAppService.mainApp.register()
    }

    private nonisolated static func unregisterMainApp() throws {
        try SMAppService.mainApp.unregister()
    }

    private nonisolated static func mapStatus(
        _ raw: RawServiceStatus,
        isUnstable: Bool
    ) -> LaunchAtLoginStatus {
        switch raw {
        case .enabled: .enabled
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound:
            isUnstable ? .unstableLocation : .off
        }
    }
}

private enum RawServiceStatus: Sendable {
    case enabled
    case requiresApproval
    case notRegistered
    case notFound
}

private struct ActionOutcome: Sendable {
    let rawStatus: RawServiceStatus
    let errorDescription: String?
}

private struct StartupRepairOutcome: Sendable {
    let status: LaunchAtLoginStatus
    let wanted: Bool
}
