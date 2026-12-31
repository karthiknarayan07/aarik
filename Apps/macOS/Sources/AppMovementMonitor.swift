import AppCore
import AppKit
import Darwin
import Foundation

/// Watches the running `.app` bundle for moves or renames on disk and offers to relaunch from the new location.
///
/// Alert strings are captured at initialization before the bundle can move, because `Bundle.main` lookups fail once
/// the running bundle changes path on disk.
@MainActor
final class AppMovementMonitor {
    private let bundleURL: URL
    private let initialPath: String
    private let movedAlertTitle: String
    private let movedAlertMessage: String
    private let movedWhileBusyAlertMessage: String
    private let busyAlertTitle: String
    private let busyAlertMessage: String
    private let relaunchButtonTitle: String
    private let laterButtonTitle: String
    private let okButtonTitle: String

    private var fileReferenceURL: URL?
    private var dispatchSource: (any DispatchSourceFileSystemObject)?
    private var activationObserver: (any NSObjectProtocol)?
    private var activeAlert: NonModalAlert?
    private weak var relaunchGate: RelaunchGate?
    private var hasPromptedForCurrentMove = false
    private var lastDetectedPath: String?

    init(bundle: Bundle = .main) {
        let name = AppInfo.displayName(in: bundle)
        bundleURL = bundle.bundleURL
        initialPath = bundle.bundleURL.standardizedFileURL.resolvingSymlinksInPath().path
        movedAlertTitle = "\(name) Was Moved"
        movedAlertMessage =
            "\(name) was moved to a new location while running. Relaunch from the new location so updates and "
            + "resources keep working reliably."
        movedWhileBusyAlertMessage =
            "\(name) was moved to a new location while running. Active work is currently in progress, so choosing "
            + "Relaunch from New Location will wait until that work finishes."
        busyAlertTitle = "Waiting for Active Work"
        busyAlertMessage =
            "\(name) is still finishing active work and will relaunch from the new location as soon as the queue "
            + "is idle."
        relaunchButtonTitle = "Relaunch from New Location"
        laterButtonTitle = "Later"
        okButtonTitle = "OK"
    }

    isolated deinit {
        dispatchSource?.cancel()
        dispatchSource = nil
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        activeAlert?.dismiss(with: .cancel)
    }

    /// Begins monitoring the bundle for moves and renames, skipping Gatekeeper App Translocation bundles.
    func start(relaunchGate: RelaunchGate) {
        stop()
        self.relaunchGate = relaunchGate
        hasPromptedForCurrentMove = false
        lastDetectedPath = nil

        guard !Self.isTranslocated(path: bundleURL.path), !Self.isTranslocated(path: initialPath) else {
            return
        }
        guard let referenceURL = (bundleURL as NSURL).fileReferenceURL() else { return }
        fileReferenceURL = referenceURL

        let fd = open(bundleURL.path, O_EVTONLY)
        if fd >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.rename, .delete],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.checkForMovement()
                }
            }
            source.setCancelHandler {
                _ = close(fd)
            }
            dispatchSource = source
            source.resume()
        }

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForMovement()
            }
        }
    }

    /// Stops monitoring and releases the file descriptor, dispatch source, and activation observer.
    func stop() {
        dispatchSource?.cancel()
        dispatchSource = nil
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        activeAlert?.dismiss(with: .cancel)
        activeAlert = nil
        fileReferenceURL = nil
    }

    private func checkForMovement() {
        guard let fileReferenceURL else { return }
        guard let currentURL = (fileReferenceURL as NSURL).filePathURL else { return }
        let currentPath = currentURL.standardizedFileURL.resolvingSymlinksInPath().path
        guard currentPath != initialPath else { return }
        guard !Self.isTranslocated(path: currentPath) else { return }
        guard !Self.isInTrash(path: currentPath) else { return }
        guard FileManager.default.fileExists(atPath: currentPath) else { return }

        if lastDetectedPath == currentPath, activeAlert?.isOpen == true || hasPromptedForCurrentMove {
            return
        }
        lastDetectedPath = currentPath
        hasPromptedForCurrentMove = true
        presentMovedAlert(newURL: currentURL)
    }

    private func presentMovedAlert(newURL: URL) {
        activeAlert?.dismiss(with: .cancel)

        let wasBusyWhenShown = relaunchGate?.isBusy ?? false
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = movedAlertTitle
        alert.informativeText = wasBusyWhenShown ? movedWhileBusyAlertMessage : movedAlertMessage
        _ = alert.addButton(withTitle: relaunchButtonTitle)
        _ = alert.addButton(withTitle: laterButtonTitle)

        activeAlert = NonModalAlert.present(alert, activateApp: true) { [weak self] response in
            guard let self else { return }
            self.activeAlert = nil
            guard response == .alertFirstButtonReturn else { return }
            self.handleRelaunchChoice(newURL: newURL, warnedAboutBusyWork: wasBusyWhenShown)
        }
    }

    private func handleRelaunchChoice(newURL: URL, warnedAboutBusyWork: Bool) {
        if let gate = relaunchGate, gate.isBusy {
            let postponed = gate.postpone { [weak self] in
                self?.relaunch(from: newURL)
            }
            if postponed {
                if !warnedAboutBusyWork {
                    presentBusyNoticeAlert()
                }
                return
            }
        }
        relaunch(from: newURL)
    }

    private func presentBusyNoticeAlert() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = busyAlertTitle
        alert.informativeText = busyAlertMessage
        _ = alert.addButton(withTitle: okButtonTitle)
        activeAlert = NonModalAlert.present(alert, activateApp: true) { [weak self] _ in
            self?.activeAlert = nil
        }
    }

    private func relaunch(from newURL: URL) {
        stop()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: newURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    private static func isTranslocated(path: String) -> Bool {
        path.contains("/.AppTranslocation/") || path.contains("AppTranslocation")
    }

    private static func isInTrash(path: String) -> Bool {
        path.contains("/.Trash/") || path.contains("/.Trashes/")
    }
}
