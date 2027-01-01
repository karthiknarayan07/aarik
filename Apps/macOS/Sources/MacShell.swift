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

/// Clipboard content awaiting a 1-click destination pick on Studio Home.
struct PendingSmartPaste: Equatable {
    let summary: String
    let options: [SmartPasteChoiceAction]
    let payload: SmartPastePayload
}

/// Files dropped onto the workbench awaiting a contextual action pick in the Universal Drop Lens.
struct PendingDropLens: Equatable {
    let urls: [URL]
    let plan: StudioLensPlan
}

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
    let toast = StudioToastCenter()
    let navHistory = StudioNavigationHistory()
    let workspaceTabs: StudioWorkspaceTabStore
    let presetFavorites: StudioPresetFavoritesStore
    @ObservationIgnored lazy var dropShelf = FloatingDropShelfController(shell: self)
    @ObservationIgnored lazy var quickLauncher = QuickLauncherController(shell: self)
    @ObservationIgnored lazy var instantHUD = InstantActionHUDController(shell: self)
    @ObservationIgnored lazy var continuityDrop = LocalContinuityDropModel(
        relaunchGate: services.relaunchGate,
        recentOutputs: recentOutputs
    ) { [weak self] received in
        self?.handleContinuityReceived(received)
    }

    private static let useIconRailDefaultsKey = "workbench.useIconRail"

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
    /// Whether the compact 64pt Liquid Glass Icon Rail is active instead of the classic sidebar.
    var useIconRail: Bool {
        didSet {
            guard useIconRail != oldValue else { return }
            services.defaults.set(useIconRail, forKey: Self.useIconRailDefaultsKey)
        }
    }
    /// The sidebar column; the View menu and the toolbar button both change it.
    var sidebarVisibility: NavigationSplitViewVisibility {
        didSet {
            guard sidebarVisibility != oldValue else { return }
            persistSidebarVisibility()
        }
    }
    /// Whether the bottom Session Outputs tray is expanded.
    var isSessionTrayExpanded = false
    /// Files dropped onto the workbench awaiting a contextual action pick in the Universal Drop Lens.
    var pendingDropLens: PendingDropLens?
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
    /// Clipboard content pasted into the studio waiting for a 1-click destination choice.
    var pendingSmartPaste: PendingSmartPaste?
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
    @ObservationIgnored private var isReplayingHistory = false
    @ObservationIgnored private var isActivatingTab = false
    @ObservationIgnored private var sessionState: MacSessionState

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
        let enabledToolIDs = Set(tools.filter { toolAvailability.isEnabled($0.id) }.map(\.id))
        let restoredSession = MacSessionStateStore.validated(
            MacSessionStateStore.load(from: defaults),
            enabledToolIDs: enabledToolIDs
        )
        self.workspaceTabs = StudioWorkspaceTabStore(defaults: defaults)
        self.presetFavorites = StudioPresetFavoritesStore(defaults: defaults)
        self.useIconRail = defaults.object(forKey: Self.useIconRailDefaultsKey) as? Bool ?? true
        self.sessionState = restoredSession
        self.sidebarVisibility = restoredSession.isSidebarHidden ? .detailOnly : .all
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
        host.openQueue = { [weak self] in
            self?.showQueue()
        }
        host.onEnqueued = { [weak self] feedback in
            guard let self else { return }
            let tint: Color =
                if feedback.startedImmediately {
                    .green
                } else if feedback.addedCount > 0 {
                    .blue
                } else {
                    .orange
                }
            let symbol =
                if feedback.startedImmediately {
                    "bolt.circle.fill"
                } else if feedback.addedCount > 0 {
                    "checkmark.circle.fill"
                } else {
                    "info.circle.fill"
                }
            self.toast.show(
                feedback.toastTitle,
                systemImage: symbol,
                tint: tint,
                duration: .seconds(3.5),
                actionLabel: feedback.showsViewQueueAction && !feedback.startedImmediately ? "View Queue" : nil,
                onAction: { [weak self] in self?.showQueue() }
            )
        }
        convert.host = host
        navHistory.record(StudioNavEntry(toolID: "home"))
        let isUITesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        if !isUITesting {
            restoreInitialWorkspaceRoute(restoredSession: restoredSession, enabledToolIDs: enabledToolIDs)
        } else {
            syncTabForPrimaryPage(.home)
        }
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
        let normalizedPage = page.flatMap { $0.isEmpty ? nil : $0 }
        if !isReplayingHistory {
            navHistory.record(StudioNavEntry(toolID: id, page: normalizedPage))
        }
        toolUsage.recordLaunch(toolID: id, page: normalizedPage)
        if id == convert.tool.id {
            if let normalizedPage, let resolved = VideoPage(persistenceKey: normalizedPage),
                resolved != .overview, resolved != .ask
            {
                scene.selection = .page(resolved)
            } else {
                scene.selection = .page(.localFiles)
            }
            requestedToolRoute = nil
        } else {
            requestedToolRoute = MacToolRoute(toolID: id, page: normalizedPage)
        }
        if !isActivatingTab {
            syncTabForTool(id: id, page: normalizedPage)
        }
        showMainWindow()
    }

    func openPrimaryPage(_ page: MacShellPage<VideoPage>) {
        if !isReplayingHistory {
            switch page {
            case .home:
                navHistory.record(StudioNavEntry(toolID: "home"))
            case .ask:
                navHistory.record(StudioNavEntry(toolID: "ask"))
            case .page(let videoPage):
                navHistory.record(StudioNavEntry(toolID: convert.tool.id, page: videoPage.persistenceKey))
            }
        }
        requestedToolRoute = nil
        scene.selection = page
        if !isActivatingTab {
            syncTabForPrimaryPage(page)
        }
        showMainWindow()
    }

    func navigateBack() {
        guard let entry = navHistory.goBack() else { return }
        replayHistoryEntry(entry)
    }

    func navigateForward() {
        guard let entry = navHistory.goForward() else { return }
        replayHistoryEntry(entry)
    }

    func persistSessionRoute(toolID: String?, page: String?) {
        let normalizedPage = toolID == nil ? nil : page.flatMap { $0.isEmpty ? nil : $0 }
        if !isActivatingTab {
            if let toolID {
                syncTabForTool(id: toolID, page: normalizedPage)
            } else if scene.selection == .home {
                syncTabForPrimaryPage(.home)
            }
        }
        let next = MacSessionState(
            activeToolID: toolID,
            activePage: normalizedPage,
            isSidebarHidden: sidebarVisibility == .detailOnly
        )
        guard next != sessionState else { return }
        sessionState = next
        MacSessionStateStore.save(next, to: services.defaults)
    }

    func syncTabForSceneSelection(_ selection: MacShellPage<VideoPage>?) {
        guard !isActivatingTab, let selection else { return }
        syncTabForPrimaryPage(selection)
    }

    /// Iconic suite emblems rendered in the vertical `StudioIconRail`.
    var railItems: [StudioRailItem] {
        var items: [StudioRailItem] = [
            StudioRailItem(
                id: "home",
                title: "Home",
                systemImage: "house.fill",
                tint: .blue,
                destination: .home
            )
        ]

        for tool in visibleTools {
            items.append(makeRailItem(for: tool))
        }

        if services.assistantAvailability.isAvailable {
            items.append(
                StudioRailItem(
                    id: "ask",
                    title: "Ask",
                    systemImage: "sparkles",
                    tint: .purple,
                    destination: .ask
                )
            )
        }

        return items
    }

    func openRailItem(_ item: StudioRailItem) {
        switch item.destination {
        case .home:
            openPrimaryPage(.home)
        case .ask:
            openPrimaryPage(.ask)
        case .media(let page):
            if !isSameSuite(workspaceTabs.activeTab.destination, .media(page: nil)),
                let existing = workspaceTabs.tabs.first(where: { isSameSuite($0.destination, .media(page: nil)) })
            {
                activateTab(existing)
            } else {
                openTool(id: convert.tool.id, page: page)
            }
        case .suite(let toolID, let page):
            let suiteTarget = StudioTabDestination.suite(toolID: toolID, page: nil)
            if !isSameSuite(workspaceTabs.activeTab.destination, suiteTarget),
                let existing = workspaceTabs.tabs.first(where: { isSameSuite($0.destination, suiteTarget) })
            {
                activateTab(existing)
            } else {
                openTool(id: toolID, page: page)
            }
        }
    }

    func activateTab(_ tab: StudioWorkspaceTab) {
        workspaceTabs.selectTab(id: tab.id)
        isActivatingTab = true
        defer { isActivatingTab = false }
        switch tab.destination {
        case .home:
            openPrimaryPage(.home)
        case .ask:
            openPrimaryPage(.ask)
        case .media(let page):
            openTool(id: convert.tool.id, page: page)
        case .suite(let toolID, let page):
            openTool(id: toolID, page: page)
        }
    }

    func closeActiveTab() {
        let previousID = workspaceTabs.activeTabID
        workspaceTabs.closeActiveTab()
        if workspaceTabs.activeTabID != previousID {
            activateTab(workspaceTabs.activeTab)
        }
    }

    @discardableResult
    func reopenLastClosedTab() -> Bool {
        guard let reopened = workspaceTabs.reopenLastClosedTab() else { return false }
        StudioHaptics.selection()
        activateTab(reopened)
        return true
    }

    func selectTab(at index: Int) {
        guard index >= 0, index < workspaceTabs.tabs.count else { return }
        workspaceTabs.selectTab(atIndex: index)
        activateTab(workspaceTabs.activeTab)
    }

    func selectLastTab() {
        guard !workspaceTabs.tabs.isEmpty else { return }
        workspaceTabs.selectLastTab()
        activateTab(workspaceTabs.activeTab)
    }

    func selectNextTab() {
        guard workspaceTabs.tabs.count > 1 else { return }
        workspaceTabs.selectNextTab()
        activateTab(workspaceTabs.activeTab)
    }

    func selectPreviousTab() {
        guard workspaceTabs.tabs.count > 1 else { return }
        workspaceTabs.selectPreviousTab()
        activateTab(workspaceTabs.activeTab)
    }

    func isPresetAvailable(_ preset: StudioSavedPreset) -> Bool {
        let resolved = resolvedRoute(for: preset)
        return toolAvailability.isEnabled(resolved.toolID)
    }

    func openPreset(_ preset: StudioSavedPreset) {
        presetFavorites.recordUse(id: preset.id)
        let resolved = resolvedRoute(for: preset)
        openTool(id: resolved.toolID, page: resolved.page)
        toast.show(
            "Opened \(preset.title)",
            systemImage: preset.systemImage,
            tint: preset.tint.color
        )
    }

    private func resolvedRoute(for preset: StudioSavedPreset) -> (toolID: String, page: String?) {
        let normalizedPage = preset.page.flatMap { $0.isEmpty ? nil : $0 }
        if tools.contains(where: { $0.id == preset.toolID }) {
            return (preset.toolID, normalizedPage)
        }
        if let normalizedPage {
            if FileLabAction(rawValue: normalizedPage) != nil {
                return (FileLabTool().id, normalizedPage)
            }
            if PDFAction(rawValue: normalizedPage) != nil {
                return (DocumentTool().id, normalizedPage)
            }
            if AudioAction(rawValue: normalizedPage) != nil {
                return (AudioTool().id, normalizedPage)
            }
            if MetadataAction(rawValue: normalizedPage) != nil {
                return (MetadataTool().id, normalizedPage)
            }
            if CleanerAction.from(page: normalizedPage) != nil {
                return (CleanerTool().id, normalizedPage)
            }
        }
        return (convert.tool.id, normalizedPage)
    }

    private func restoreInitialWorkspaceRoute(
        restoredSession: MacSessionState,
        enabledToolIDs: Set<String>
    ) {
        switch workspaceTabs.activeTab.destination {
        case .ask:
            scene.selection = .ask
            requestedToolRoute = nil
            navHistory.record(StudioNavEntry(toolID: "ask"))
            return
        case .media(let page) where enabledToolIDs.contains(convert.tool.id):
            applyInitialMediaPage(page)
            requestedToolRoute = nil
            navHistory.record(StudioNavEntry(toolID: convert.tool.id, page: page))
            return
        case .suite(let toolID, let page) where enabledToolIDs.contains(toolID):
            requestedToolRoute = MacToolRoute(toolID: toolID, page: page)
            navHistory.record(StudioNavEntry(toolID: toolID, page: page))
            return
        case .home, .media, .suite:
            break
        }

        if let toolID = restoredSession.activeToolID {
            if toolID == convert.tool.id {
                applyInitialMediaPage(restoredSession.activePage)
                requestedToolRoute = nil
            } else {
                requestedToolRoute = MacToolRoute(toolID: toolID, page: restoredSession.activePage)
            }
            navHistory.record(StudioNavEntry(toolID: toolID, page: restoredSession.activePage))
            syncTabForTool(id: toolID, page: restoredSession.activePage)
        } else {
            syncTabForPrimaryPage(.home)
        }
    }

    private func applyInitialMediaPage(_ page: String?) {
        let normalizedPage = page.flatMap { $0.isEmpty ? nil : $0 }
        if let normalizedPage, let resolved = VideoPage(persistenceKey: normalizedPage),
            resolved != .overview, resolved != .ask
        {
            scene.selection = .page(resolved)
        } else {
            scene.selection = .page(.localFiles)
        }
    }

    func toggleSessionOutputsTray() {
        isSessionTrayExpanded.toggle()
    }

    func toggleIconRail() {
        useIconRail.toggle()
    }

    func presentUniversalDropLens(for urls: [URL]) {
        guard !urls.isEmpty else { return }
        let plan = StudioUniversalActionLensEngine.plan(for: urls, includeMacShelf: true)
        guard !plan.suggestions.isEmpty else { return }
        pendingDropLens = PendingDropLens(urls: urls, plan: plan)
        showMainWindow()
    }

    func dismissUniversalDropLens() {
        pendingDropLens = nil
    }

    func executeDropLensAction(_ kind: StudioLensActionKind) {
        guard let pending = pendingDropLens else { return }
        let urls = pending.urls
        pendingDropLens = nil

        switch kind {
        case .mediaOptimize:
            openTool(id: convert.tool.id)
            if !urls.isEmpty { convert.addFiles(urls) }
        case .videoCrop:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .videoCrop) }
            openTool(id: FileLabTool().id, page: FileLabAction.videoCrop.id)
        case .videoStoryboard:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .videoStoryboard) }
            openTool(id: FileLabTool().id, page: FileLabAction.videoStoryboard.id)
        case .imageStudio:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .imageStudio) }
            openTool(id: FileLabTool().id, page: FileLabAction.imageStudio.id)
        case .batchResize:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .batchResize) }
            openTool(id: FileLabTool().id, page: FileLabAction.batchResize.id)
        case .exifFrameWatermark:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .watermarkFrame) }
            openTool(id: FileLabTool().id, page: FileLabAction.watermarkFrame.id)
        case .colorPalette:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .colorPalette) }
            openTool(id: FileLabTool().id, page: FileLabAction.colorPalette.id)
        case .photoCollage:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .photoCollage) }
            openTool(id: FileLabTool().id, page: FileLabAction.photoCollage.id)
        case .pdfCompress:
            if !urls.isEmpty { pdf.receive(PDFServiceRequest(action: .compress, urls: urls)) }
            openTool(id: DocumentTool().id, page: PDFAction.compress.id)
        case .pdfMerge:
            if !urls.isEmpty { pdf.receive(PDFServiceRequest(action: .merge, urls: urls)) }
            openTool(id: DocumentTool().id, page: PDFAction.merge.id)
        case .pdfOrganize:
            if !urls.isEmpty { pdf.receive(PDFServiceRequest(action: .organize, urls: urls)) }
            openTool(id: DocumentTool().id, page: PDFAction.organize.id)
        case .pdfBatchOCR:
            if !urls.isEmpty { pdf.receive(PDFServiceRequest(action: .batchOCR, urls: urls)) }
            openTool(id: DocumentTool().id, page: PDFAction.batchOCR.id)
        case .pdfFillForm:
            if !urls.isEmpty { pdf.receive(PDFServiceRequest(action: .fillForm, urls: urls)) }
            openTool(id: DocumentTool().id, page: PDFAction.fillForm.id)
        case .extractPDFTables:
            if !urls.isEmpty { pdf.receive(PDFServiceRequest(action: .extractTables, urls: urls)) }
            openTool(id: DocumentTool().id, page: PDFAction.extractTables.id)
        case .editPDFOutline:
            if !urls.isEmpty { pdf.receive(PDFServiceRequest(action: .outlineEditor, urls: urls)) }
            openTool(id: DocumentTool().id, page: PDFAction.outlineEditor.id)
        case .stripMetadata:
            if !urls.isEmpty { metadata.receive(urls: urls, action: .scrub) }
            openTool(id: MetadataTool().id, page: MetadataAction.scrub.id)
        case .specMatrix:
            if !urls.isEmpty { metadata.receive(urls: urls, action: .specMatrix) }
            openTool(id: MetadataTool().id, page: MetadataAction.specMatrix.id)
        case .archivePeek:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .archivePeek) }
            openTool(id: FileLabTool().id, page: FileLabAction.archivePeek.id)
        case .dataTable:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .dataTable) }
            openTool(id: FileLabTool().id, page: FileLabAction.dataTable.id)
        case .checksum:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .checksum) }
            openTool(id: FileLabTool().id, page: FileLabAction.checksum.id)
        case .checksumManifest:
            receiveChecksumManifestURLs(urls)
            openTool(id: FileLabTool().id, page: FileLabAction.checksumManifest.id)
        case .cleanArchive:
            if !urls.isEmpty { fileLab.receive(urls: urls, action: .archive) }
            openTool(id: FileLabTool().id, page: FileLabAction.archive.id)
        case .continuityDrop:
            if !urls.isEmpty { continuityDrop.addFiles(urls) }
            openContinuityDrop()
        case .dropShelf:
            if !urls.isEmpty { dropShelf.stage(urls: urls) }
        }

        let toastMessage = kind == .dropShelf ? "Sent to Drop Shelf" : "Opened in \(kind.title)"
        toast.show(toastMessage, systemImage: kind.systemImage, tint: kind.tint)
    }

    @discardableResult
    func deliverDroppedFiles(_ urls: [URL], to destination: StudioTabDestination) -> Bool {
        guard !urls.isEmpty else { return false }
        switch destination {
        case .home, .ask:
            presentUniversalDropLens(for: urls)
            return true
        case .media(let page):
            openTool(id: convert.tool.id, page: page)
            convert.addFiles(urls)
            let countText = urls.count == 1 ? "1 file" : "\(urls.count) files"
            toast.show("Added \(countText)", systemImage: convert.tool.systemImage, tint: .blue)
            return true
        case .suite(let toolID, let page):
            if toolID == DocumentTool().id {
                let action = page.flatMap(PDFAction.init(rawValue:)) ?? (urls.count >= 2 ? .merge : .compress)
                pdf.receive(PDFServiceRequest(action: action, urls: urls))
                openTool(id: toolID, page: action.id)
                toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint.color)
                return true
            }
            if toolID == AudioTool().id {
                let action = page.flatMap(AudioAction.init(rawValue:)) ?? .transcribe
                audio.receive(urls: urls, action: action)
                openTool(id: toolID, page: action.id)
                toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint.color)
                return true
            }
            if toolID == MetadataTool().id {
                let action = page.flatMap(MetadataAction.init(rawValue:)) ?? .scrub
                metadata.receive(urls: urls, action: action)
                openTool(id: toolID, page: action.id)
                toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint.color)
                return true
            }
            if toolID == CleanerTool().id {
                let action = page.flatMap(CleanerAction.from(page:)) ?? .duplicates
                cleaner.receive(urls: urls, action: action)
                openTool(id: toolID, page: action.id)
                toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint.color)
                return true
            }
            if toolID == FileLabTool().id {
                let action = page.flatMap(FileLabAction.init(rawValue:)) ?? .archive
                if action == .checksumManifest {
                    receiveChecksumManifestURLs(urls)
                } else {
                    fileLab.receive(urls: urls, action: action)
                }
                openTool(id: toolID, page: action.id)
                toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint.color)
                return true
            }
            presentUniversalDropLens(for: urls)
            return true
        }
    }

    private struct TabDescriptor {
        let destination: StudioTabDestination
        let title: String
        let systemImage: String
        let tint: SidebarTint
    }

    private func makeRailItem(for tool: any Tool) -> StudioRailItem {
        if tool.id == convert.tool.id {
            return StudioRailItem(
                id: tool.id,
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .blue,
                destination: .media(page: nil),
                badgeCount: services.activity.queue,
                isActiveWork: services.activity.runningProgress != nil
            )
        }
        if tool.id == DocumentTool().id {
            return StudioRailItem(
                id: tool.id,
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .orange,
                destination: .suite(toolID: tool.id, page: nil),
                isActiveWork: pdf.hasWork
            )
        }
        if tool.id == AudioTool().id {
            return StudioRailItem(
                id: tool.id,
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .teal,
                destination: .suite(toolID: tool.id, page: nil),
                isActiveWork: audio.hasWork
            )
        }
        if tool.id == MetadataTool().id {
            return StudioRailItem(
                id: tool.id,
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .green,
                destination: .suite(toolID: tool.id, page: nil),
                isActiveWork: metadata.hasWork
            )
        }
        if tool.id == CleanerTool().id {
            return StudioRailItem(
                id: tool.id,
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .pink,
                destination: .suite(toolID: tool.id, page: nil),
                isActiveWork: cleaner.hasWork
            )
        }
        if tool.id == FileLabTool().id {
            return StudioRailItem(
                id: tool.id,
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .indigo,
                destination: .suite(toolID: tool.id, page: nil),
                isActiveWork: fileLab.hasWork
            )
        }
        return StudioRailItem(
            id: tool.id,
            title: tool.title,
            systemImage: tool.systemImage,
            tint: .blue,
            destination: .suite(toolID: tool.id, page: nil)
        )
    }

    private func syncTabForTool(id: String, page: String?) {
        let descriptor = tabDescriptor(forToolID: id, page: page)
        applyTabDescriptor(descriptor)
    }

    private func syncTabForPrimaryPage(_ page: MacShellPage<VideoPage>) {
        let descriptor = tabDescriptor(forPrimaryPage: page)
        applyTabDescriptor(descriptor)
    }

    private func applyTabDescriptor(_ descriptor: TabDescriptor) {
        let current = workspaceTabs.activeTab.destination
        if current == descriptor.destination {
            return
        }
        if isSameSuite(current, descriptor.destination) {
            workspaceTabs.updateActiveDestination(
                descriptor.destination,
                title: descriptor.title,
                systemImage: descriptor.systemImage,
                tint: descriptor.tint
            )
        } else {
            workspaceTabs.openOrFocus(
                destination: descriptor.destination,
                title: descriptor.title,
                systemImage: descriptor.systemImage,
                tint: descriptor.tint
            )
        }
    }

    private func isSameSuite(_ lhs: StudioTabDestination, _ rhs: StudioTabDestination) -> Bool {
        switch (lhs, rhs) {
        case (.home, .home), (.ask, .ask), (.media, .media):
            true
        case (.suite(let leftID, _), .suite(let rightID, _)):
            leftID == rightID
        default:
            false
        }
    }

    private func tabDescriptor(forToolID id: String, page: String?) -> TabDescriptor {
        if id == convert.tool.id {
            if let page, let videoPage = VideoPage(persistenceKey: page),
                videoPage != .overview, videoPage != .ask, videoPage != .localFiles
            {
                return TabDescriptor(
                    destination: .media(page: page),
                    title: videoPage.title,
                    systemImage: videoPage.systemImage,
                    tint: videoPage.tint
                )
            }
            return TabDescriptor(
                destination: .media(page: nil),
                title: convert.tool.title,
                systemImage: convert.tool.systemImage,
                tint: .blue
            )
        }
        if id == DocumentTool().id {
            if let page, let action = PDFAction(rawValue: page) {
                return TabDescriptor(
                    destination: .suite(toolID: id, page: action.id),
                    title: action.title,
                    systemImage: action.systemImage,
                    tint: action.tint
                )
            }
            let tool = DocumentTool()
            return TabDescriptor(
                destination: .suite(toolID: id, page: nil),
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .orange
            )
        }
        if id == AudioTool().id {
            if let page, let action = AudioAction(rawValue: page) {
                return TabDescriptor(
                    destination: .suite(toolID: id, page: action.id),
                    title: action.title,
                    systemImage: action.systemImage,
                    tint: action.tint
                )
            }
            let tool = AudioTool()
            return TabDescriptor(
                destination: .suite(toolID: id, page: nil),
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .teal
            )
        }
        if id == MetadataTool().id {
            if let page, let action = MetadataAction(rawValue: page) {
                return TabDescriptor(
                    destination: .suite(toolID: id, page: action.id),
                    title: action.title,
                    systemImage: action.systemImage,
                    tint: action.tint
                )
            }
            let tool = MetadataTool()
            return TabDescriptor(
                destination: .suite(toolID: id, page: nil),
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .green
            )
        }
        if id == CleanerTool().id {
            if let page, let action = CleanerAction.from(page: page) {
                return TabDescriptor(
                    destination: .suite(toolID: id, page: action.id),
                    title: action.title,
                    systemImage: action.systemImage,
                    tint: action.tint
                )
            }
            let tool = CleanerTool()
            return TabDescriptor(
                destination: .suite(toolID: id, page: nil),
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .pink
            )
        }
        if id == FileLabTool().id {
            if let page, let action = FileLabAction(rawValue: page) {
                return TabDescriptor(
                    destination: .suite(toolID: id, page: action.id),
                    title: action.title,
                    systemImage: action.systemImage,
                    tint: action.tint
                )
            }
            let tool = FileLabTool()
            return TabDescriptor(
                destination: .suite(toolID: id, page: nil),
                title: tool.title,
                systemImage: tool.systemImage,
                tint: .indigo
            )
        }
        let matched = tools.first(where: { $0.id == id })
        return TabDescriptor(
            destination: .suite(toolID: id, page: page),
            title: matched?.title ?? id,
            systemImage: matched?.systemImage ?? "square.grid.2x2",
            tint: .blue
        )
    }

    private func tabDescriptor(forPrimaryPage page: MacShellPage<VideoPage>) -> TabDescriptor {
        switch page {
        case .home:
            return TabDescriptor(
                destination: .home,
                title: "Studio",
                systemImage: "sparkles.rectangle.stack.fill",
                tint: .blue
            )
        case .ask:
            return TabDescriptor(
                destination: .ask,
                title: "Ask",
                systemImage: "sparkles",
                tint: .purple
            )
        case .page(let videoPage):
            if videoPage == .localFiles {
                return TabDescriptor(
                    destination: .media(page: nil),
                    title: convert.tool.title,
                    systemImage: convert.tool.systemImage,
                    tint: .blue
                )
            }
            return TabDescriptor(
                destination: .media(page: videoPage.persistenceKey),
                title: videoPage.title,
                systemImage: videoPage.systemImage,
                tint: videoPage.tint
            )
        }
    }

    private func persistSidebarVisibility() {
        let next = MacSessionState(
            activeToolID: sessionState.activeToolID,
            activePage: sessionState.activePage,
            isSidebarHidden: sidebarVisibility == .detailOnly
        )
        guard next != sessionState else { return }
        sessionState = next
        MacSessionStateStore.save(next, to: services.defaults)
    }

    func openSuite(at index: Int) {
        if index == 0 {
            openPrimaryPage(.home)
            return
        }
        let visible = visibleTools
        let toolIndex = index - 1
        guard toolIndex >= 0, toolIndex < visible.count else { return }
        openTool(id: visible[toolIndex].id)
    }

    func smartPasteFromClipboard() {
        let pasteboard = NSPasteboard.general
        var urls =
            (pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL]) ?? []

        if urls.isEmpty, let tempImageURL = writeClipboardImageToTempFile(from: pasteboard) {
            urls = [tempImageURL]
        }

        let text = pasteboard.string(forType: .string)
        let decision = SmartPasteClassifier.classify(urls: urls, text: text, hasImage: false)

        switch decision {
        case .empty:
            toast.show("Clipboard is empty", systemImage: "clipboard", tint: .secondary)
        case .direct(let destination):
            pendingSmartPaste = nil
            switch destination {
            case .devUtils(let pastedText):
                loadDevUtilsText(pastedText)
                openTool(id: FileLabTool().id, page: FileLabAction.devUtils.id)
                toast.show(
                    "Opened in Dev Utils",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    tint: .orange
                )
            case .qrStudio:
                openTool(id: FileLabTool().id, page: FileLabAction.qrStudio.id)
                toast.show("Opened in QR Studio", systemImage: "qrcode.viewfinder", tint: .teal)
            case .fileLabVault(let url):
                fileLab.receive(urls: [url], action: .archive)
                openTool(id: FileLabTool().id, page: FileLabAction.archive.id)
                toast.show("Loaded vault", systemImage: "archivebox.fill", tint: .indigo)
            case .archivePeek(let url):
                fileLab.receive(urls: [url], action: .archivePeek)
                openTool(id: FileLabTool().id, page: FileLabAction.archivePeek.id)
                toast.show("Opened in Archive Peek & Extract", systemImage: "doc.zipper", tint: .indigo)
            case .dataTable(let url):
                fileLab.receive(urls: [url], action: .dataTable)
                openTool(id: FileLabTool().id, page: FileLabAction.dataTable.id)
                toast.show("Opened in Data Table Studio", systemImage: "tablecells.badge.ellipsis", tint: .teal)
            case .checksumManifest(let url):
                receiveChecksumManifestURLs([url])
                openTool(id: FileLabTool().id, page: FileLabAction.checksumManifest.id)
                toast.show("Opened in Folder Checksum Manifest", systemImage: "checkmark.seal.fill", tint: .green)
            }
        case .choose(let summary, let options, let payload):
            pendingSmartPaste = PendingSmartPaste(summary: summary, options: options, payload: payload)
            openPrimaryPage(.home)
        }
    }

    func executeSmartPaste(_ action: SmartPasteChoiceAction) {
        guard let pending = pendingSmartPaste else { return }
        pendingSmartPaste = nil

        let files: [URL]
        let text: String?
        switch pending.payload {
        case .files(let urls):
            files = urls
            text = nil
        case .text(let value):
            files = []
            text = value
        }

        switch action {
        case .imageStudio:
            if !files.isEmpty { fileLab.receive(urls: files, action: .imageStudio) }
            openTool(id: FileLabTool().id, page: FileLabAction.imageStudio.id)
        case .batchResize:
            if !files.isEmpty { fileLab.receive(urls: files, action: .batchResize) }
            openTool(id: FileLabTool().id, page: FileLabAction.batchResize.id)
        case .watermarkFrame:
            if !files.isEmpty { fileLab.receive(urls: files, action: .watermarkFrame) }
            openTool(id: FileLabTool().id, page: FileLabAction.watermarkFrame.id)
        case .colorPalette:
            if !files.isEmpty { fileLab.receive(urls: files, action: .colorPalette) }
            openTool(id: FileLabTool().id, page: FileLabAction.colorPalette.id)
        case .videoCrop:
            if !files.isEmpty { fileLab.receive(urls: files, action: .videoCrop) }
            openTool(id: FileLabTool().id, page: FileLabAction.videoCrop.id)
        case .videoStoryboard:
            if !files.isEmpty { fileLab.receive(urls: files, action: .videoStoryboard) }
            openTool(id: FileLabTool().id, page: FileLabAction.videoStoryboard.id)
        case .mediaStudio:
            openTool(id: convert.tool.id)
            if !files.isEmpty { convert.addFiles(files) }
        case .pdfCompress:
            if !files.isEmpty { pdf.receive(PDFServiceRequest(action: .compress, urls: files)) }
            openTool(id: DocumentTool().id, page: PDFAction.compress.id)
        case .pdfMerge:
            if !files.isEmpty { pdf.receive(PDFServiceRequest(action: .merge, urls: files)) }
            openTool(id: DocumentTool().id, page: PDFAction.merge.id)
        case .pdfOrganize:
            if !files.isEmpty { pdf.receive(PDFServiceRequest(action: .organize, urls: files)) }
            openTool(id: DocumentTool().id, page: PDFAction.organize.id)
        case .pdfBatchOCR:
            if !files.isEmpty { pdf.receive(PDFServiceRequest(action: .batchOCR, urls: files)) }
            openTool(id: DocumentTool().id, page: PDFAction.batchOCR.id)
        case .extractTables:
            if !files.isEmpty { pdf.receive(PDFServiceRequest(action: .extractTables, urls: files)) }
            openTool(id: DocumentTool().id, page: PDFAction.extractTables.id)
        case .outlineEditor:
            if !files.isEmpty { pdf.receive(PDFServiceRequest(action: .outlineEditor, urls: files)) }
            openTool(id: DocumentTool().id, page: PDFAction.outlineEditor.id)
        case .stripMetadata:
            if !files.isEmpty { metadata.receive(urls: files, action: .scrub) }
            openTool(id: MetadataTool().id, page: MetadataAction.scrub.id)
        case .archivePeek:
            if !files.isEmpty { fileLab.receive(urls: files, action: .archivePeek) }
            openTool(id: FileLabTool().id, page: FileLabAction.archivePeek.id)
        case .cleanArchive:
            if !files.isEmpty { fileLab.receive(urls: files, action: .archive) }
            openTool(id: FileLabTool().id, page: FileLabAction.archive.id)
        case .continuityDrop:
            if !files.isEmpty { continuityDrop.addFiles(files) }
            openContinuityDrop()
        case .devUtils:
            if let text { loadDevUtilsText(text) }
            openTool(id: FileLabTool().id, page: FileLabAction.devUtils.id)
        case .qrStudio:
            openTool(id: FileLabTool().id, page: FileLabAction.qrStudio.id)
        }

        toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)
    }

    func clearPendingSmartPaste() {
        pendingSmartPaste = nil
    }

    func chainOutputs(_ urls: [URL], to target: StudioOutputChainTarget) {
        guard !urls.isEmpty else { return }
        switch target {
        case .stripMetadata:
            metadata.receive(urls: urls, action: .scrub)
            openTool(id: MetadataTool().id, page: MetadataAction.scrub.id)
        case .mediaStudio:
            openTool(id: convert.tool.id)
            convert.addFiles(urls)
        case .watermarkFrame:
            fileLab.receive(urls: urls, action: .watermarkFrame)
            openTool(id: FileLabTool().id, page: FileLabAction.watermarkFrame.id)
        case .extractTables:
            pdf.receive(PDFServiceRequest(action: .extractTables, urls: urls))
            openTool(id: DocumentTool().id, page: PDFAction.extractTables.id)
        case .outlineEditor:
            pdf.receive(PDFServiceRequest(action: .outlineEditor, urls: urls))
            openTool(id: DocumentTool().id, page: PDFAction.outlineEditor.id)
        case .archivePeek:
            fileLab.receive(urls: urls, action: .archivePeek)
            openTool(id: FileLabTool().id, page: FileLabAction.archivePeek.id)
        case .dataTable:
            fileLab.receive(urls: urls, action: .dataTable)
            openTool(id: FileLabTool().id, page: FileLabAction.dataTable.id)
        case .checksumManifest:
            receiveChecksumManifestURLs(urls)
            openTool(id: FileLabTool().id, page: FileLabAction.checksumManifest.id)
        case .cleanArchive:
            fileLab.receive(urls: urls, action: .archive)
            openTool(id: FileLabTool().id, page: FileLabAction.archive.id)
        case .continuityDrop:
            continuityDrop.addFiles(urls)
            openContinuityDrop()
        case .dropShelf:
            dropShelf.stage(urls: urls)
        }
        toast.show("Sent to \(target.title)", systemImage: target.systemImage, tint: target.tint)
    }

    private func receiveChecksumManifestURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let manifestURL = urls.first { url in
            let ext = url.pathExtension.lowercased()
            return !url.hasDirectoryPath && (ext == "sha256" || ext == "sha512")
        }
        let folderURL = urls.first { url in
            let ext = url.pathExtension.lowercased()
            return url.hasDirectoryPath || (ext != "sha256" && ext != "sha512")
        }
        if let folderURL {
            fileLab.receive(urls: [folderURL], action: .checksumManifest)
        }
        if let manifestURL {
            fileLab.checksumManifest.selectManifest(manifestURL)
        }
    }

    private func replayHistoryEntry(_ entry: StudioNavEntry) {
        isReplayingHistory = true
        defer { isReplayingHistory = false }
        if entry.toolID == "home" {
            openPrimaryPage(.home)
        } else if entry.toolID == "ask" {
            openPrimaryPage(.ask)
        } else {
            openTool(id: entry.toolID, page: entry.page)
        }
    }

    private func writeClipboardImageToTempFile(from pasteboard: NSPasteboard) -> URL? {
        let pngData: Data?
        if let rawPNG = pasteboard.data(forType: .png), !rawPNG.isEmpty {
            pngData = rawPNG
        } else if let image = NSImage(pasteboard: pasteboard),
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let encoded = bitmap.representation(using: .png, properties: [:])
        {
            pngData = encoded
        } else {
            pngData = nil
        }
        guard let pngData, !pngData.isEmpty else { return nil }
        let tempURL = URL.temporaryDirectory
            .appendingPathComponent("studio-paste-\(UUID().uuidString).png")
        do {
            try pngData.write(to: tempURL, options: .atomic)
            return tempURL
        } catch {
            return nil
        }
    }

    private func loadDevUtilsText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
        {
            fileLab.devUtils.selectMode(.json)
            fileLab.devUtils.paste(trimmed)
        } else if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            trimmed.split(separator: ".", omittingEmptySubsequences: false).count == 3
        {
            fileLab.devUtils.selectMode(.jwt)
            fileLab.devUtils.paste(trimmed)
        } else {
            fileLab.devUtils.inputText = text
        }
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
        useIconRail = defaults.object(forKey: Self.useIconRailDefaultsKey) as? Bool ?? true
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

    func syncWorkspaceActivity() {
        syncWorkspaceTask(
            id: "workspace.pdf",
            source: "Documents",
            isWorking: pdf.hasWork,
            activeTitle: "Documents Processing",
            finishedTitle: "Documents Finished"
        )
        syncWorkspaceTask(
            id: "workspace.audio",
            source: "Audio",
            isWorking: audio.hasWork,
            activeTitle: "Audio Processing",
            finishedTitle: "Audio Finished"
        )
        syncWorkspaceTask(
            id: "workspace.fileLab",
            source: "File Lab",
            isWorking: fileLab.hasWork,
            activeTitle: "File Lab Processing",
            finishedTitle: "File Lab Finished"
        )
        syncWorkspaceTask(
            id: "workspace.cleaner",
            source: "Cleaner",
            isWorking: cleaner.hasWork,
            activeTitle: "Cleaner Scanning",
            finishedTitle: "Cleaner Finished"
        )
        syncWorkspaceTask(
            id: "workspace.metadata",
            source: "Metadata",
            isWorking: metadata.hasWork,
            activeTitle: "Metadata Processing",
            finishedTitle: "Metadata Finished"
        )

        let activeTransfers = continuityDrop.transfers.filter { !$0.isFinished }
        let transferProgresses: [Double] = activeTransfers.compactMap { transfer in
            if case .transferring(let fraction) = transfer.status { return fraction }
            return nil
        }
        let averageTransferProgress: Double? =
            transferProgresses.isEmpty
            ? nil
            : transferProgresses.reduce(0, +) / Double(transferProgresses.count)
        let transferDetail: String? =
            if activeTransfers.count == 1 {
                activeTransfers[0].fileName
            } else if !activeTransfers.isEmpty {
                "\(activeTransfers.count) active transfers"
            } else {
                nil
            }
        syncWorkspaceTask(
            id: "workspace.continuity",
            source: "Continuity",
            isWorking: !activeTransfers.isEmpty,
            activeTitle: "Transferring Files",
            finishedTitle: "Transfer Complete",
            activeDetail: transferDetail,
            activeProgress: averageTransferProgress
        )
    }

    private func syncWorkspaceTask(
        id: String,
        source: String,
        isWorking: Bool,
        activeTitle: String,
        finishedTitle: String,
        activeDetail: String? = nil,
        activeProgress: Double? = nil
    ) {
        if isWorking {
            globalActivity.upsertTask(
                StudioGlobalTask(
                    id: id,
                    source: source,
                    title: activeTitle,
                    detail: activeDetail,
                    progress: activeProgress,
                    state: .running,
                    outputURLs: [],
                    timestamp: .now
                )
            )
        } else if globalActivity.tasks.contains(where: { $0.id == id && $0.state.isActive }) {
            globalActivity.upsertTask(
                StudioGlobalTask(
                    id: id,
                    source: source,
                    title: finishedTitle,
                    detail: "Ready",
                    progress: 1.0,
                    state: .completed,
                    outputURLs: [],
                    timestamp: .now
                )
            )
        }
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
