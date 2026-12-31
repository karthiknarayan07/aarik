import AppCore
import AppKit
import Foundation
import Observation
import Photos
import Speech
import UserNotifications

/// System and folder permissions surfaced in the Mac Permissions portal.
enum StudioPermissionKind: String, CaseIterable, Identifiable, Sendable {
    case photos
    case notifications
    case speechRecognition
    case watchedFolders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photos: "Photos Library"
        case .notifications: "Notifications"
        case .speechRecognition: "Speech Recognition"
        case .watchedFolders: "Watched Folders"
        }
    }

    var summary: String {
        switch self {
        case .photos:
            "Reads your Photos library to browse videos and audit library hygiene without changing originals."
        case .notifications:
            "Alerts you when background batches or quick runs finish while the window is hidden."
        case .speechRecognition:
            "Transcribes spoken audio on this Mac using Apple’s on-device speech engine."
        case .watchedFolders:
            "Monitors folders you selected in Autopilot to process newly added files automatically."
        }
    }

    var systemImage: String {
        switch self {
        case .photos: "photo.on.rectangle"
        case .notifications: "bell.badge"
        case .speechRecognition: "waveform"
        case .watchedFolders: "folder.badge.gearshape"
        }
    }

    var dependentToolIDs: [String] {
        switch self {
        case .photos: ["convert", "cleaner"]
        case .notifications: ["convert"]
        case .speechRecognition: ["audio"]
        case .watchedFolders: ["convert", "metadata"]
        }
    }
}

/// Normalized authorization state for a permission displayed in the portal.
enum StudioPermissionStatus: Equatable, Sendable {
    case granted
    case limited
    case denied
    case notDetermined
    case unknown

    var label: String {
        switch self {
        case .granted: "Granted"
        case .limited: "Limited"
        case .denied: "Denied"
        case .notDetermined: "Not Requested"
        case .unknown: "Unknown"
        }
    }

    var isGrantedOrLimited: Bool {
        self == .granted || self == .limited
    }
}

/// Reads public system permission states and refreshes automatically when the app regains focus.
@MainActor
@Observable
final class PermissionsManager {
    private(set) var statuses: [StudioPermissionKind: StudioPermissionStatus] = [:]

    @ObservationIgnored private var activationObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var lastWatchedFolderCount = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init() {
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refresh(watchedFolderCount: self.lastWatchedFolderCount)
            }
        }
    }

    isolated deinit {
        refreshTask?.cancel()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    /// Returns the last known status for `kind`, defaulting to `.unknown` before the first refresh.
    func status(for kind: StudioPermissionKind) -> StudioPermissionStatus {
        statuses[kind] ?? .unknown
    }

    /// Queries Photos, Speech Recognition, Notifications, and Watched Folders states off the main actor.
    func refresh(watchedFolderCount: Int) {
        lastWatchedFolderCount = watchedFolderCount
        let watchedStatus: StudioPermissionStatus = watchedFolderCount > 0 ? .granted : .notDetermined
        statuses[.watchedFolders] = watchedStatus

        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { () -> PermissionSnapshot in
                let photos = Self.mapPhotosStatus(PHPhotoLibrary.authorizationStatus(for: .readWrite))
                let speech = Self.mapSpeechStatus(SFSpeechRecognizer.authorizationStatus())
                let notificationSettings = await UNUserNotificationCenter.current().notificationSettings()
                let notifications = Self.mapNotificationStatus(notificationSettings.authorizationStatus)
                return PermissionSnapshot(
                    photos: photos,
                    notifications: notifications,
                    speechRecognition: speech
                )
            }.value
            guard let self, !Task.isCancelled else { return }
            self.statuses = [
                .photos: snapshot.photos,
                .notifications: snapshot.notifications,
                .speechRecognition: snapshot.speechRecognition,
                .watchedFolders: watchedStatus,
            ]
        }
    }

    /// Returns `true` when `kind` is granted or limited even though every tool that uses it is disabled.
    func isUnusedWarning(
        for kind: StudioPermissionKind,
        availability: ToolAvailabilityStore
    ) -> Bool {
        guard status(for: kind).isGrantedOrLimited else { return false }
        let dependentIDs = kind.dependentToolIDs
        guard !dependentIDs.isEmpty else { return false }
        return dependentIDs.allSatisfy { !availability.isEnabled($0) }
    }

    /// Opens the matching macOS Privacy & Security or Notifications pane in System Settings.
    func openSystemSettings(for kind: StudioPermissionKind) {
        guard let url = Self.systemSettingsURL(for: kind) else { return }
        NSWorkspace.shared.open(url)
    }

    private static func systemSettingsURL(for kind: StudioPermissionKind) -> URL? {
        let string =
            switch kind {
            case .photos:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos"
            case .notifications:
                "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
            case .speechRecognition:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
            case .watchedFolders:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
            }
        return URL(string: string)
    }

    private nonisolated static func mapPhotosStatus(_ status: PHAuthorizationStatus) -> StudioPermissionStatus {
        switch status {
        case .authorized: .granted
        case .limited: .limited
        case .denied, .restricted: .denied
        case .notDetermined: .notDetermined
        @unknown default: .unknown
        }
    }

    private nonisolated static func mapSpeechStatus(
        _ status: SFSpeechRecognizerAuthorizationStatus
    ) -> StudioPermissionStatus {
        switch status {
        case .authorized: .granted
        case .denied, .restricted: .denied
        case .notDetermined: .notDetermined
        @unknown default: .unknown
        }
    }

    private nonisolated static func mapNotificationStatus(_ status: UNAuthorizationStatus) -> StudioPermissionStatus {
        switch status {
        case .authorized: .granted
        case .provisional: .limited
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .unknown
        }
    }
}

private struct PermissionSnapshot: Sendable {
    let photos: StudioPermissionStatus
    let notifications: StudioPermissionStatus
    let speechRecognition: StudioPermissionStatus
}
