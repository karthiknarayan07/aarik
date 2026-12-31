import AppCore
import AppKit
import Foundation
import Observation
import Sparkle

/// In-app updates through Sparkle. The updater starts only when the build names an update feed and the public key
/// that signs it (`SUFeedURL`, `SUPublicEDKey`); development builds leave them empty and never touch the network.
@MainActor
@Observable
final class Updater {
    /// Whether this build can update itself. When false the updater is never started.
    let isConfigured: Bool
    /// False while a check or an update is already under way, and always false when the updater isn't configured.
    private(set) var canCheckForUpdates = false
    /// When Sparkle last checked for updates, if ever.
    private(set) var lastUpdateCheckDate: Date?
    /// Sparkle keeps the choice in the app's defaults; the build's default is on (`SUEnableAutomaticChecks`).
    var automaticallyChecksForUpdates: Bool {
        didSet {
            guard isConfigured, controller.updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates
            else { return }
            controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }
    /// Whether Sparkle automatically downloads available updates in the background.
    var automaticallyDownloadsUpdates: Bool {
        didSet {
            guard isConfigured, controller.updater.automaticallyDownloadsUpdates != automaticallyDownloadsUpdates
            else { return }
            controller.updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastCheckDateObservation: NSKeyValueObservation?

    @ObservationIgnored private let delegate: RelaunchDelegate
    @ObservationIgnored private let userDriverDelegate: UserDriverDelegate

    /// `relaunchGate` decides when an installed update may relaunch the app: not while the queue is working.
    init(
        relaunchGate: RelaunchGate,
        bundle: Bundle = .main,
        isWindowOnScreen: @escaping @MainActor () -> Bool = { false },
        onPostGentleUpdateReminder: (@MainActor (_ version: String) -> Void)? = nil,
        onClearUpdateReminder: (@MainActor () -> Void)? = nil
    ) {
        let configured = Self.hasValue(bundle, "SUFeedURL") && Self.hasValue(bundle, "SUPublicEDKey")
        isConfigured = configured
        delegate = RelaunchDelegate(gate: relaunchGate)
        userDriverDelegate = UserDriverDelegate(
            isWindowOnScreen: isWindowOnScreen,
            onPostGentleUpdateReminder: onPostGentleUpdateReminder,
            onClearUpdateReminder: onClearUpdateReminder
        )
        // A renamed Sparkle callback would silently stop holding the relaunch or gentle reminders; fail loudly in
        // development.
        assert(
            delegate.responds(
                to: NSSelectorFromString("updater:shouldPostponeRelaunchForUpdate:untilInvokingBlock:")),
            "RelaunchDelegate no longer implements Sparkle's postpone-relaunch callback")
        assert(
            userDriverDelegate.responds(
                to: NSSelectorFromString("supportsGentleScheduledUpdateReminders")),
            "UserDriverDelegate no longer implements Sparkle's gentle reminder capability")
        assert(
            userDriverDelegate.responds(
                to: NSSelectorFromString(
                    "standardUserDriverShouldHandleShowingScheduledUpdate:andInImmediateFocus:")),
            "UserDriverDelegate no longer implements Sparkle's scheduled update visibility callback")
        assert(
            userDriverDelegate.responds(
                to: NSSelectorFromString("standardUserDriverWillHandleShowingUpdate:forUpdate:state:")),
            "UserDriverDelegate no longer implements Sparkle's update presentation callback")
        assert(
            userDriverDelegate.responds(
                to: NSSelectorFromString("standardUserDriverDidReceiveUserAttentionForUpdate:")),
            "UserDriverDelegate no longer implements Sparkle's user attention callback")
        controller = SPUStandardUpdaterController(
            startingUpdater: configured,
            updaterDelegate: delegate,
            userDriverDelegate: userDriverDelegate
        )
        automaticallyChecksForUpdates = configured && controller.updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = configured && controller.updater.automaticallyDownloadsUpdates
        guard configured else { return }
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) {
            [weak self] _, change in
            // Sparkle changes the property on the main thread.
            let canCheck = change.newValue ?? false
            MainActor.assumeIsolated { self?.canCheckForUpdates = canCheck }
        }
        lastCheckDateObservation = controller.updater.observe(\.lastUpdateCheckDate, options: [.initial, .new]) {
            [weak self] _, change in
            // Sparkle changes the property on the main thread.
            let lastCheck: Date? = change.newValue ?? nil
            MainActor.assumeIsolated { self?.lastUpdateCheckDate = lastCheck }
        }
    }

    /// Shows Sparkle's update window: the progress of the check, then the result.
    func checkForUpdates() {
        guard isConfigured else { return }
        controller.checkForUpdates(nil)
    }

    private static func hasValue(_ bundle: Bundle, _ key: String) -> Bool {
        let value = bundle.object(forInfoDictionaryKey: key) as? String ?? ""
        return !value.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// Sparkle's delegate (it keeps only a weak reference, so `Updater` owns it). Delays the relaunch after an install
/// until the queue is idle; the update itself still downloads and installs in the background.
final class RelaunchDelegate: NSObject, SPUUpdaterDelegate {
    /// Sparkle calls its delegate on the main thread.
    private let gate: RelaunchGate

    init(gate: RelaunchGate) { self.gate = gate }

    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        let handler = UncheckedSendable(installHandler)
        return MainActor.assumeIsolated {
            gate.postpone { handler.value() }
        }
    }
}

/// Sparkle's standard user driver delegate (it keeps only a weak reference, so `Updater` owns it). Defers scheduled
/// update alerts to a gentle notification whenever the app is inactive or its main window is off screen.
@MainActor
final class UserDriverDelegate: NSObject, SPUStandardUserDriverDelegate {
    private let isWindowOnScreen: @MainActor () -> Bool
    private let onPostGentleUpdateReminder: (@MainActor (_ version: String) -> Void)?
    private let onClearUpdateReminder: (@MainActor () -> Void)?

    init(
        isWindowOnScreen: @escaping @MainActor () -> Bool,
        onPostGentleUpdateReminder: (@MainActor (_ version: String) -> Void)?,
        onClearUpdateReminder: (@MainActor () -> Void)?
    ) {
        self.isWindowOnScreen = isWindowOnScreen
        self.onPostGentleUpdateReminder = onPostGentleUpdateReminder
        self.onClearUpdateReminder = onClearUpdateReminder
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        MainActor.assumeIsolated {
            UpdateReminderPolicy.presentationMode(
                userInitiated: immediateFocus,
                appIsActive: NSApp.isActive,
                windowOnScreen: isWindowOnScreen()
            ) == .presentWindowImmediately
        }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        let version = update.displayVersionString
        let userInitiated = state.userInitiated
        guard !userInitiated && !handleShowingUpdate else { return }
        MainActor.assumeIsolated {
            onPostGentleUpdateReminder?(version)
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated {
            onClearUpdateReminder?()
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            onClearUpdateReminder?()
        }
    }
}

private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
