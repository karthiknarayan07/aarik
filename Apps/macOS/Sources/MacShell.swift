import AppCore
import AppKit
import AppServices
import AppUI
import AudioTool
import CleanerTool
import Convert
import ConvertUI
import FileLabTool
import Foundation
import MetadataTool
import Observation
import PDFTool
import PhotosLibrary
import QuickRunService
import SwiftUI

/// The Mac composition root: builds `AppServices`, `ConvertModel` and `ConvertMacScene`, and connects the
/// AppKit/Mac-only entry points (main window, menu bar, Dock, Services, Shortcuts) to them.
@MainActor
@Observable
final class MacShell {
    /// The one shell of the process: the window, quick runs, Dock drops and Open With all share its services.
    /// Created by `AppDelegate.init`, before any scene.
    static let shared = MacShell()

    let services: AppServices
    let convert: ConvertModel
    let scene: ConvertMacScene
    let tools: [any Tool]
    let pdf: PDFWorkspace
    let audio: AudioWorkspace
    let metadata: MetadataWorkspace
    let cleaner: CleanerWorkspace
    let fileLab: FileLabWorkspace
    let clipboardGuard: ClipboardGuard
    let folderWatcher: FolderWatcher
    let toolUsage: ToolUsageStore
    let toolAvailability: ToolAvailabilityStore
    let recentOutputs: RecentOutputsStore
    let globalHotkey: GlobalHotkeyManager
    let launchAtLogin: LaunchAtLoginManager
    let permissions: PermissionsManager
    let storageInspector: AppStorageInspector
    let appMovementMonitor = AppMovementMonitor()
    let queryMemory = CommandBarQueryMemoryStore()
    let highlightsTracker: ReleaseHighlightsTracker
    let globalActivity: StudioGlobalActivityModel
    let declarativeConfigURL: URL
    @ObservationIgnored lazy var dropShelf = FloatingDropShelfController(shell: self)
    @ObservationIgnored lazy var quickLauncher = QuickLauncherController(shell: self)
    @ObservationIgnored lazy var instantHUD = InstantActionHUDController(shell: self)
    @ObservationIgnored lazy var continuityDrop = LocalContinuityDropModel(
        relaunchGate: services.relaunchGate,
        recentOutputs: recentOutputs
    ) { [weak self] received in
        self?.handleContinuityReceived(received)
    }

    /// User-selected app appearance (`System`, `Light`, or `Dark`).
    var appearance: AppAppearance {
        didSet {
            guard appearance != oldValue else { return }
            services.defaults.set(appearance.rawValue, forKey: AppAppearance.defaultsKey)
        }
    }
    /// User-selected interface density (`Comfortable` or `Compact`).
    var density: StudioDensity {
        didSet {
            guard density != oldValue else { return }
            StudioDensity.save(density, in: services.defaults)
        }
    }
    /// Selected workspace starter preset shown in the welcome setup flow.
    var selectedWelcomePreset: ToolSetupPreset {
        didSet {
            guard !isSyncingWelcomePreset, selectedWelcomePreset != oldValue else { return }
            toolAvailability.applyPreset(selectedWelcomePreset, allToolIDs: tools.map(\.id))
        }
    }
    /// The sidebar column; the View menu and the toolbar button both change it.
    var sidebarVisibility = NavigationSplitViewVisibility.automatic
    /// Whether the ⌘K Command Palette sheet is presented in the main window.
    var isShowingCommandPalette = false
    /// Whether the visual Workflow Recipes Studio sheet is presented in the main window.
    var isShowingRecipesStudio = false
    /// Whether the keyboard shortcuts cheat sheet (`⌘/`) is presented in the main window.
    var isShowingShortcutsSheet = false
    /// Whether the 3-step studio welcome and setup sheet is presented in the main window.
    var isShowingWelcomeSetup = false
    /// Whether the What’s New release highlights sheet is presented in the main window.
    var isShowingWhatsNew = false
    /// Whether the live Diagnostics Console sheet is presented in the main window.
    var isShowingDiagnostics = false
    /// Whether the local Mac ↔ iPhone/iPad Continuity Drop sheet is presented.
    var isShowingContinuityDrop = false
    /// Whether the floating always-on-top drop shelf is currently visible.
    var isDropShelfVisible = false
    /// A tool page the window should show next (set by a Finder service; the window clears it once it has).
    var requestedToolRoute: MacToolRoute?
    /// Supported non-media or mixed files dropped onto the menu bar waiting for an action choice.
    var pendingDrop: UniversalDropPartition?
    /// Files dropped onto the main window Home launchpad waiting for a 1-click action choice.
    var pendingWindowDrop: UniversalDropPartition?
    /// The main window, owned by `AppDelegate` (see `MainWindowController`).
    @ObservationIgnored weak var mainWindow: NSWindow?
    @ObservationIgnored var openMenuBarPopover: (@MainActor () -> Void)?

    /// Tools currently enabled by `toolAvailability`, preserving registration order.
    var visibleTools: [any Tool] {
        tools.filter { toolAvailability.isEnabled($0.id) }
    }

    /// The quick runs started from the menu bar (several can overlap), shown in its popover.
    var menuBarRuns = MenuBarRunBoard()
    /// Whether the menu bar popover is open; a run started there reports itself, so its banner is skipped then.
    @ObservationIgnored var isStatusPopoverVisible = false

    @ObservationIgnored let notifier = QueueNotifier()
    /// The quick runs of the last week, so their jobs get their own notification.
    @ObservationIgnored let quickRunStore: QuickRunStore
    @ObservationIgnored lazy var quickRun = makeQuickRun()
    /// The Shortcuts, Siri and Spotlight action: files or a selection of the libraries, as one quick run.
    @ObservationIgnored lazy var shrinkVideosAction = makeShrinkVideosAction()
    /// Told when an intent run arrives, so a launch it started stays windowless (set by `AppDelegate`).
    @ObservationIgnored var intentRunHandler: (@MainActor () -> Void)?
    /// Tracks completed job IDs already recorded into `recentOutputs` during this session.
    @ObservationIgnored private var recordedJobIDs: Set<UUID> = []
    @ObservationIgnored private var hasSeededRecordedJobs = false
    /// Tracks completion timestamps for queue jobs synced to `globalActivity` so restored history doesn't linger.
    @ObservationIgnored private var finishedJobTimestamps: [UUID: Date] = [:]
    @ObservationIgnored private var hasSeededGlobalActivity = false
    @ObservationIgnored private var isSyncingWelcomePreset = false

    init(
        directory: URL = MacShell.supportDirectory(), defaults: UserDefaults = .standard,
        photoStore: any PhotoStore = PhotoKitStore()
    ) {
        let declarativeURL = SettingsBackupService.defaultDeclarativeConfigURL()
        _ = SettingsBackupService.applyDeclarativeConfigIfPresent(at: declarativeURL, to: defaults)
        self.declarativeConfigURL = declarativeURL
        let migrationReport = SettingsMigrationRunner.run(in: defaults)

        let services = AppServices(directory: directory, defaults: defaults, photoStore: photoStore)
        if !migrationReport.failures.isEmpty {
            let errorLog = services.errorLog
            let failures = migrationReport.failures
            Task {
                for failure in failures {
                    await errorLog.record(
                        source: "SettingsMigration",
                        message: "\(failure.stepID): \(failure.message)"
                    )
                }
            }
        }
        let convert = ConvertModel(services: services)
        self.services = services
        self.convert = convert
        self.scene = ConvertMacScene(model: convert)
        let tools = ToolRegistry.tools(
            for: .macOS,
            from: [convert.tool, DocumentTool(), AudioTool(), MetadataTool(), CleanerTool(), FileLabTool()])
        self.tools = tools
        let recentOutputs = RecentOutputsStore(defaults: defaults)
        self.recentOutputs = recentOutputs
        self.pdf = PDFWorkspace(
            relaunchGate: services.relaunchGate, defaults: defaults, recentOutputs: recentOutputs)
        self.audio = AudioWorkspace(relaunchGate: services.relaunchGate, assistantClient: services.assistantClient)
        self.metadata = MetadataWorkspace(
            relaunchGate: services.relaunchGate, assistantClient: services.assistantClient,
            recentOutputs: recentOutputs)
        self.cleaner = CleanerWorkspace(relaunchGate: services.relaunchGate)
        self.fileLab = FileLabWorkspace(relaunchGate: services.relaunchGate, recentOutputs: recentOutputs)
        self.clipboardGuard = ClipboardGuard(pasteboard: SystemClipboardPasteboard(), defaults: defaults)
        self.folderWatcher = FolderWatcher(defaults: defaults)
        self.toolUsage = ToolUsageStore(defaults: defaults)
        let toolAvailability = ToolAvailabilityStore(
            defaults: defaults, protectedToolIDs: [convert.tool.id])
        self.toolAvailability = toolAvailability
        self.globalHotkey = GlobalHotkeyManager(defaults: defaults)
        self.launchAtLogin = LaunchAtLoginManager(defaults: defaults)
        self.permissions = PermissionsManager()
        self.storageInspector = AppStorageInspector(appDataURL: directory)
        self.highlightsTracker = ReleaseHighlightsTracker(defaults: defaults)
        self.globalActivity = StudioGlobalActivityModel(linkedActivityLog: services.activityLog)
        self.appearance = AppAppearance.sanitized(defaults.string(forKey: AppAppearance.defaultsKey))
        self.density = StudioDensity.current(in: defaults)
        self.selectedWelcomePreset = Self.matchingWelcomePreset(
            toolAvailability: toolAvailability, toolIDs: tools.map(\.id))
        self.quickRunStore = QuickRunStore(directory: directory)
        // Quick runs announce themselves; the generic "Queue finished" is for the window's jobs.
        services.jobsExcludedFromRunSummary = { [quickRunStore] in quickRunStore.jobIDs }
        services.observeJobs { [weak self] jobs in
            guard let self else { return }
            self.menuBarRuns.dropStale(presentJobs: Set(jobs.map(\.id)))
            self.recordCompletedJobs(jobs)
            self.syncGlobalActivity(jobs: jobs)
        }
        services.observeRunFinished { [weak self] summary in
            guard let self else { return }
            // Quiet only when the app is active with its window on screen; the Activity lists show the result.
            if NotificationPolicy.shouldPost(appIsActive: NSApp.isActive, windowOnScreen: self.isMainWindowVisible) {
                self.notifier.post(title: "Queue finished", body: ActivityText.notificationBody(summary))
            }
        }
        var host = ConvertHost()
        host.showMainWindow = { [weak self] in self?.showMainWindow() }
        host.undoManager = { [weak self] in self?.mainWindow?.undoManager }
        host.open = { urls in for url in urls { NSWorkspace.shared.open(url) } }
        host.reveal = { urls in NSWorkspace.shared.activateFileViewerSelecting(urls) }
        host.showInPhotos = { identifier in
            if let url = PhotosDeepLink.assetURL(localIdentifier: identifier), NSWorkspace.shared.open(url) {
                return
            }
            // The address didn't open: at least bring Photos forward.
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        host.openPhotosAccessSettings = { PrivacySettings.open(PrivacySettings.photos) }
        host.beep = { NSSound.beep() }
        host.requestNotificationAuthorization = { [weak self] in self?.notifier.requestAuthorizationOnce() }
        convert.host = host
    }

    func start() async {
        await convert.start()
        await quickRun.start()
        clipboardGuard.start()
        startAutopilot()
        globalHotkey.start { [weak self] in
            self?.toggleQuickLauncher()
        }
        appMovementMonitor.start(relaunchGate: services.relaunchGate)
        launchAtLogin.repairAtStartup()
        permissions.refresh(watchedFolderCount: folderWatcher.rules.count)
        storageInspector.refresh()
        let isUITesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        if !isUITesting {
            if StudioWelcomeState.shouldPresentOnMacLaunch(defaults: services.defaults) {
                highlightsTracker.markSeen(version: AppInfo.version)
                isShowingWelcomeSetup = true
            } else if highlightsTracker.shouldPresentOnLaunch(currentVersion: AppInfo.version) {
                highlightsTracker.markSeen(version: AppInfo.version)
                isShowingWhatsNew = true
            }
        }
    }

    func prepareForTermination() async {
        appMovementMonitor.stop()
        globalHotkey.stop()
        quickLauncher.hide()
        instantHUD.hide()
        clipboardGuard.stop()
        folderWatcher.stop()
        await continuityDrop.cancelAndWait()
        await convert.prepareForTermination()
    }

    func showQueue() {
        convert.showQueue()
    }

    func openTool(id: String, page: String? = nil) {
        toolUsage.recordLaunch(toolID: id, page: page)
        if id == convert.tool.id {
            scene.selection = .page(.localFiles)
            requestedToolRoute = nil
        } else {
            requestedToolRoute = MacToolRoute(toolID: id, page: page)
        }
        showMainWindow()
    }

    func openPrimaryPage(_ page: MacShellPage<VideoPage>) {
        requestedToolRoute = nil
        scene.selection = page
        showMainWindow()
    }

    func toggleQuickLauncher() {
        quickLauncher.toggle()
    }

    func openCommandPalette() {
        quickLauncher.show()
    }

    func toggleInstantHUD() {
        instantHUD.toggle()
    }

    func presentInstantHUD(with urls: [URL]) {
        instantHUD.present(with: urls)
    }

    func openRecipesStudio() {
        showMainWindow()
        isShowingRecipesStudio = true
    }

    func openKeyboardShortcuts() {
        showMainWindow()
        isShowingShortcutsSheet = true
    }

    func openWelcomeGuide() {
        syncWelcomePresetFromAvailability()
        showMainWindow()
        isShowingWelcomeSetup = true
    }

    func finishWelcomeSetup() {
        StudioWelcomeState.markCompleted(in: services.defaults)
        isShowingWelcomeSetup = false
    }

    func openWhatsNew() {
        highlightsTracker.markSeen(version: AppInfo.version)
        showMainWindow()
        isShowingWhatsNew = true
    }

    func openDiagnostics() {
        showMainWindow()
        isShowingDiagnostics = true
    }

    func openContinuityDrop() {
        showMainWindow()
        isShowingContinuityDrop = true
    }

    func handleContinuityReceived(_ received: ContinuityReceivedFile) {
        isShowingContinuityDrop = false
        let url = received.url
        switch received.targetHint {
        case .auto:
            handleWindowDrop([url])
        case .convert:
            openTool(id: convert.tool.id)
            handleWindowDrop([url])
        case .pdf:
            pdf.receive(PDFServiceRequest(action: .compress, urls: [url]))
            openTool(id: DocumentTool().id, page: PDFAction.compress.id)
        case .privacy:
            metadata.receive(urls: [url], action: .scrub)
            openTool(id: MetadataTool().id, page: MetadataAction.scrub.id)
        case .fileLab:
            fileLab.receive(urls: [url], action: .archive)
            openTool(id: FileLabTool().id, page: FileLabAction.archive.id)
        case .cleaner:
            cleaner.receive(urls: [url], action: .duplicates)
            openTool(id: CleanerTool().id, page: CleanerAction.duplicates.id)
        }
    }

    /// Builds a privacy-redacted offline diagnostics report for copying or saving in Settings.
    func buildDiagnosticsReport(redactUserPaths: Bool = true) async -> String {
        let errors = await services.errorLog.entries()
        let activities = services.activityLog.entries
        let enabledIDs = visibleTools.map(\.id)
        let disabledIDs = tools.map(\.id).filter { !toolAvailability.isEnabled($0) }
        let osLines = await Task.detached(priority: .utility) {
            DiagnosticsExporter.collectRecentOSLogLines()
        }.value
        let snapshot = DiagnosticsSnapshot(
            enabledToolIDs: enabledIDs,
            disabledToolIDs: disabledIDs,
            recentErrors: errors,
            recentActivities: activities,
            osLogLines: osLines
        )
        return DiagnosticsExporter.renderReport(snapshot, redactUserPaths: redactUserPaths)
    }

    /// Re-reads in-memory stores after importing a settings backup or resetting portable preferences.
    func reloadPreferencesAfterBackupChange() {
        let defaults = services.defaults
        appearance = AppAppearance.sanitized(defaults.string(forKey: AppAppearance.defaultsKey))
        density = StudioDensity.current(in: defaults)
        toolAvailability.reloadFromDefaults()
        syncWelcomePresetFromAvailability()
        globalHotkey.reloadFromDefaults()
        services.speed = services.settings.speed
        convert.applyDefaultAdvancedOptions()
        convert.applyDefaultSaveLocation()
    }

    private func syncWelcomePresetFromAvailability() {
        let matched = Self.matchingWelcomePreset(
            toolAvailability: toolAvailability, toolIDs: tools.map(\.id))
        guard selectedWelcomePreset != matched else { return }
        isSyncingWelcomePreset = true
        selectedWelcomePreset = matched
        isSyncingWelcomePreset = false
    }

    private static func matchingWelcomePreset(
        toolAvailability: ToolAvailabilityStore,
        toolIDs: [String]
    ) -> ToolSetupPreset {
        let allIDs = Set(toolIDs)
        for preset in ToolSetupPreset.allCases {
            let expectedDisabled: Set<String>
            if let enabledIDs = preset.enabledIDs {
                expectedDisabled = allIDs
                    .subtracting(enabledIDs)
                    .subtracting(toolAvailability.protectedToolIDs)
            } else {
                expectedDisabled = []
            }
            if toolAvailability.disabledToolIDs == expectedDisabled {
                return preset
            }
        }
        return .allTools
    }

    private func recordCompletedJobs(_ jobs: [Job]) {
        if !hasSeededRecordedJobs {
            hasSeededRecordedJobs = true
            for job in jobs {
                if case .completed = job.state {
                    recordedJobIDs.insert(job.id)
                }
            }
            return
        }
        for job in jobs {
            guard case .completed(let outcome) = job.state,
                outcome.output.isFileURL,
                recordedJobIDs.insert(job.id).inserted
            else { continue }
            recentOutputs.record(
                toolID: job.toolID,
                actionTitle: job.displayName,
                outputs: [outcome.output],
                inputCount: 1,
                bytesSaved: max(0, outcome.bytesBefore - outcome.bytesAfter)
            )
        }
    }

    func syncGlobalActivity(jobs: [Job]) {
        let isPaused = services.queuePause.isPaused
        let presentIDs = Set(jobs.map(\.id))
        finishedJobTimestamps = finishedJobTimestamps.filter { presentIDs.contains($0.key) }

        let now = Date.now
        let restoredFallback = now.addingTimeInterval(-60)
        if !hasSeededGlobalActivity {
            hasSeededGlobalActivity = true
            for job in jobs {
                switch job.state {
                case .completed, .keptAsIs, .failed:
                    finishedJobTimestamps[job.id] = min(job.createdAt, restoredFallback)
                case .queued, .running:
                    break
                }
            }
        }

        var activeTasks: [StudioGlobalTask] = []
        var finishedTasks: [StudioGlobalTask] = []

        for job in jobs {
            switch job.state {
            case .running(let progress):
                finishedJobTimestamps.removeValue(forKey: job.id)
                activeTasks.append(
                    StudioGlobalTask(
                        id: job.id.uuidString,
                        source: StudioGlobalActivityModel.queueSource,
                        title: job.displayName,
                        detail: job.phase,
                        progress: progress,
                        state: .running,
                        outputURLs: [],
                        timestamp: job.createdAt
                    )
                )
            case .queued:
                finishedJobTimestamps.removeValue(forKey: job.id)
                activeTasks.append(
                    StudioGlobalTask(
                        id: job.id.uuidString,
                        source: StudioGlobalActivityModel.queueSource,
                        title: job.displayName,
                        detail: isPaused ? "Paused" : "Queued",
                        progress: nil,
                        state: isPaused ? .paused : .running,
                        outputURLs: [],
                        timestamp: job.createdAt
                    )
                )
            case .completed(let outcome):
                let timestamp = finishedJobTimestamps[job.id] ?? now
                finishedJobTimestamps[job.id] = timestamp
                let detail =
                    outcome.savedBytes > 0
                    ? "Saved \(ByteFormat.string(outcome.savedBytes))"
                    : "Finished"
                finishedTasks.append(
                    StudioGlobalTask(
                        id: job.id.uuidString,
                        source: StudioGlobalActivityModel.queueSource,
                        title: job.displayName,
                        detail: detail,
                        progress: 1.0,
                        state: .completed,
                        outputURLs: outcome.output.isFileURL ? [outcome.output] : [],
                        timestamp: timestamp
                    )
                )
            case .keptAsIs(let reason, _):
                let timestamp = finishedJobTimestamps[job.id] ?? now
                finishedJobTimestamps[job.id] = timestamp
                finishedTasks.append(
                    StudioGlobalTask(
                        id: job.id.uuidString,
                        source: StudioGlobalActivityModel.queueSource,
                        title: job.displayName,
                        detail: reason,
                        progress: 1.0,
                        state: .completed,
                        outputURLs: [],
                        timestamp: timestamp
                    )
                )
            case .failed(let reason, _):
                let timestamp = finishedJobTimestamps[job.id] ?? now
                finishedJobTimestamps[job.id] = timestamp
                finishedTasks.append(
                    StudioGlobalTask(
                        id: job.id.uuidString,
                        source: StudioGlobalActivityModel.queueSource,
                        title: job.displayName,
                        detail: reason,
                        progress: nil,
                        state: .failed,
                        outputURLs: [],
                        timestamp: timestamp
                    )
                )
            }
        }

        globalActivity.syncQueueTasks(activeTasks + finishedTasks.reversed(), isPaused: isPaused)
    }

    func openSettings() {
        NSApp.unhide(nil)
        NSApp.activate()
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    /// Application Support/<bundle id>.
    nonisolated static func supportDirectory() -> URL {
        // `-uiTesting <folder>` keeps a test launch away from the real library and queue. Debug builds only, and only
        // from the launch arguments: a Release build can't be pointed elsewhere, by argument or by a stored setting.
        #if DEBUG
            if let folder = LaunchArguments.value(of: "-uiTesting", in: ProcessInfo.processInfo.arguments) {
                return URL(filePath: folder, directoryHint: .isDirectory)
            }
        #endif
        return AppServices.supportDirectory(bundleIdentifier: Bundle.main.bundleIdentifier)
    }
}
