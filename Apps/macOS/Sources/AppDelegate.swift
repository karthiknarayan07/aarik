import AppCore
import AppKit
import AppUI
import ConvertUI
import PDFTool
import PhotosLibrary
import QuickRunService
import UserNotifications

/// Owns the shell and the updater for the app's lifetime: starts the queue at launch and lets work settle before
/// quitting.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let shell: MacShell
    let updater: Updater
    private var isTerminating = false
    /// Clears Photos input left behind by a crash or quit. It starts as soon as launch begins, overlapping the
    /// window and menu construction; the queue waits for it.
    private var workFolderSweep: Task<Void, Never>?
    private var volumeObservers: [any NSObjectProtocol] = []
    /// The main window lives as long as the app; closing it only hides it.
    private var windowController: MainWindowController?
    private let menuFixups = MenuFixups()
    private var statusItemController: StatusItemController?
    private var dockTile: DockTileController?
    /// Kept for the app's lifetime: `NSApp.servicesProvider` doesn't retain it.
    private var serviceProvider: ServiceProvider?
    /// Movies from the Services menu before launch finished; always a quick run, never the window.
    private var serviceFiles = LaunchBuffer<URL>()
    /// PDF actions from the Services menu before launch finished; they need the window.
    private var pdfRequests = LaunchBuffer<PDFServiceRequest>()
    /// Files opened (Dock drop, Open With) before launch finished; delivered once it has, exactly once.
    private var openedFiles = LaunchBuffer<URL>()
    /// Quick-run notification responses that arrived before launch finished (a click that relaunched the app).
    private var notificationResponses = LaunchBuffer<UUID>()
    /// Intent runs (Shortcuts, Finder Quick Action, Siri, Spotlight) that arrived before launch finished.
    private var intentRuns = LaunchBuffer<Bool>()

    /// Set before launch finishes, so a click on a notification that relaunched the app reaches `didReceive`.
    func applicationWillFinishLaunching(_ notification: Notification) {
        menuFixups.start()
        let workFolder = WorkFolder.standard()
        workFolderSweep = Task.detached(priority: .utility) { workFolder.sweep() }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let review = UNNotificationAction(
            identifier: QuickRunNotice.reviewAction, title: QuickRunNotice.reviewActionTitle, options: [.foreground])
        let showQueue = UNNotificationAction(
            identifier: QueueNotice.showQueueAction, title: QueueNotice.showQueueTitle, options: [.foreground])
        let viewUpdate = UNNotificationAction(
            identifier: UpdateNotice.viewAction, title: UpdateNotice.viewActionTitle, options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: QuickRunNotice.category, actions: [review], intentIdentifiers: []),
            UNNotificationCategory(identifier: QueueNotice.category, actions: [showQueue], intentIdentifiers: []),
            UNNotificationCategory(identifier: UpdateNotice.category, actions: [viewUpdate], intentIdentifiers: []),
        ])
    }

    override init() {
        let shell = MacShell.shared
        self.shell = shell
        assert(
            shell.tools.contains { $0.id == shell.scene.tool.id },
            "The Mac app hosts a tool that is not for macOS")
        updater = Updater(
            relaunchGate: shell.services.relaunchGate,
            isWindowOnScreen: { [weak shell] in shell?.isMainWindowVisible ?? false },
            onPostGentleUpdateReminder: { [weak shell] version in
                shell?.notifier.postUpdateReminder(version: version)
            },
            onClearUpdateReminder: { [weak shell] in
                shell?.notifier.clearUpdateReminder()
            }
        )
        super.init()
        shell.intentRunHandler = { [weak self] in _ = self?.intentRuns.receive([true]) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        QuitConfirmation.watchForPowerOff()
        windowController = MainWindowController(shell: shell)
        menuFixups.sweep()
        let statusItem = StatusItemController(shell: shell)
        statusItem.start()
        statusItemController = statusItem
        let dock = DockTileController(shell: shell)
        dock.start()
        dockTile = dock
        let provider = ServiceProvider(
            receive: { [weak self] urls in self?.receiveServiceFiles(urls) },
            receivePDF: { [weak self] request in self?.receivePDFRequest(request) })
        serviceProvider = provider
        NSApp.servicesProvider = provider
        NSUpdateDynamicServices()
        // Photos input left behind by a crash or quit is cleared before the queue starts, so a job can't create
        // its folder while the sweep runs. Opened files and notification responses stay buffered until the queue
        // runs, so a quick run can't start it early.
        let sweep = workFolderSweep
        Task {
            await sweep?.value
            // Quitting during launch: the queue never starts and nothing is routed.
            guard !isTerminating else { return }
            await shell.start()
            routeLaunch()
        }
        // A drive coming or going changes which library files are there.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            volumeObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshLibrary() }
                })
        }
    }

    /// Files that came with the launch are a quick run and leave the window hidden; any other launch (or a
    /// notification click that needs the window) shows it.
    private func routeLaunch() {
        let files = openedFiles.launchFinished()
        let serviced = serviceFiles.launchFinished()
        let responses = notificationResponses.launchFinished()
        // An intent run that started this launch is a quick run: the window stays hidden. One that arrives later
        // leaves the window as it is.
        let intents = intentRuns.launchFinished()
        let pdfs = pdfRequests.launchFinished()
        let plan = LaunchWindowPlan.plan(
            openedFileCount: files.count + serviced.count, hasNotificationResponse: !responses.isEmpty || !pdfs.isEmpty,
            hasIntentRun: !intents.isEmpty)
        if plan == .show {
            shell.showMainWindow()
        }
        if !files.isEmpty { shell.openFiles(files) }
        if !serviced.isEmpty { shell.runQuickly(serviced) }
        for runID in responses { Task { await shell.reviewQuickRun(runID) } }
        for request in pdfs { shell.openPDF(request) }
    }

    /// Quick runs outlive the window, so closing it never quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A click on the Dock icon brings the window back after it was closed or minimized.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !shell.isMainWindowVisible { shell.showMainWindow() }
        return false
    }

    /// Dock drop and Finder's Open With, at cold launch and while running. SwiftUI's `onOpenURL` isn't used, so each
    /// event arrives here once. With the window on screen the files join Local Files; otherwise they are a quick run.
    func application(_ application: NSApplication, open urls: [URL]) {
        let now = openedFiles.receive(urls)
        if !now.isEmpty { shell.openFiles(now) }
    }

    /// The Services menu's "Shrink Videos": always a quick run. A service that launched the app waits for launch.
    private func receiveServiceFiles(_ urls: [URL]) {
        let now = serviceFiles.receive(urls)
        if !now.isEmpty { shell.runQuickly(now) }
    }

    /// The Services menu's PDF items: always the window, on the action's page. A service that launched the app waits
    /// for launch.
    private func receivePDFRequest(_ request: PDFServiceRequest) {
        for request in pdfRequests.receive([request]) { shell.openPDF(request) }
    }

    /// The Dock menu: what is converting, Pause or Resume Queue, Show Queue and Add Videos…. The system adds its own
    /// items below.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let state = dockTile?.state ?? DockTileState(jobs: shell.services.jobs, name: \.displayName)
        let menu = NSMenu()
        for item in DockMenu.items(for: state, isPaused: shell.services.isQueuePaused) {
            switch item.kind {
            case .separator:
                menu.addItem(.separator())
            case .status:
                let line = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                line.isEnabled = false
                menu.addItem(line)
            case .pauseOrResume:
                menu.addItem(dockItem(item, #selector(dockPauseOrResume)))
            case .showQueue:
                menu.addItem(dockItem(item, #selector(dockShowQueue)))
            case .addVideos:
                menu.addItem(dockItem(item, #selector(dockAddVideos)))
            }
        }
        return menu
    }

    private func dockItem(_ item: DockMenuItem, _ action: Selector) -> NSMenuItem {
        let menuItem = NSMenuItem(title: item.title, action: action, keyEquivalent: "")
        menuItem.target = self
        menuItem.isEnabled = item.isEnabled
        return menuItem
    }

    @objc private func dockPauseOrResume() { shell.convert.perform(.pauseOrResumeQueue) }

    @objc private func dockShowQueue() { shell.showQueue() }

    @objc private func dockAddVideos() { shell.convert.perform(.addVideos) }

    /// Opts into macOS 14+ secure window restoration, avoiding AppKit console warnings.
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// A click on a quick run's notification (or its Review action) shows the skipped files; one on the queue's
    /// "Queue finished" notification (or its Show Queue action) shows the queue; an update reminder opens Sparkle.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        if content.categoryIdentifier == UpdateNotice.category {
            await MainActor.run {
                NSApp.activate()
                updater.checkForUpdates()
            }
            return
        }
        if content.categoryIdentifier == QueueNotice.category {
            await showQueueFromNotification()
            return
        }
        guard content.categoryIdentifier == QuickRunNotice.category,
            let runID = (content.userInfo[QuickRunNotice.runIDKey] as? String).flatMap(UUID.init(uuidString:))
        else { return }
        await receiveReviewRequest(runID)
    }

    private func showQueueFromNotification() async {
        // A click that relaunched the app waits for launch to finish, so the window isn't shown half-built.
        await shell.services.waitUntilStarted()
        shell.showQueue()
    }

    private func receiveReviewRequest(_ runID: UUID) async {
        let now = notificationResponses.receive([runID])
        for runID in now { await shell.reviewQuickRun(runID) }
    }

    /// Files may have been moved, deleted or restored while the app was in the background.
    func applicationDidBecomeActive(_ notification: Notification) {
        refreshLibrary()
    }

    private func refreshLibrary() {
        let library = shell.convert.library
        Task { await library.refreshAvailability() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        // Work under way: ask first, unless the system is logging out or restarting. The running job and the rest of
        // the queue are saved as queued below and continue next launch.
        let hasIndependentWork =
            shell.pdf.hasWork || shell.audio.hasWork || shell.metadata.hasWork || shell.cleaner.hasWork
            || shell.fileLab.hasWork
        if QuitPolicy.needsConfirmation(
            jobs: shell.services.jobs, isQueuePaused: shell.services.queuePause.isPaused,
            isSessionEnding: QuitConfirmation.isSessionEnding, hasIndependentWork: hasIndependentWork)
            && !QuitConfirmation.confirmStop(
                queueStartsAutomatically: shell.services.settings.autoStartQueue,
                automaticPause: shell.services.queuePause.automatic, hasPDFWork: hasIndependentWork,
                hasQueueWork: RelaunchGate.isBusy(
                    jobs: shell.services.jobs, isQueuePaused: shell.services.queuePause.isPaused))
        {
            return .terminateCancel
        }
        isTerminating = true
        Task {
            // Pending library saves finish and the running job goes back to the queue for next launch.
            await shell.pdf.cancelAllAndWait()
            await shell.audio.cancelAllAndWait()
            await shell.metadata.cancelAllAndWait()
            await shell.cleaner.cancelAllAndWait()
            await shell.fileLab.cancelAllAndWait()
            await shell.prepareForTermination()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
