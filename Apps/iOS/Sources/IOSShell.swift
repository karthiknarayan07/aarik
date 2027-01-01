import AppCore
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
import SwiftUI
import UIKit

/// Multi-option clipboard payload awaiting a user's one-tap destination choice.
struct PendingSmartPaste: Equatable, Sendable {
    let summary: String
    let options: [SmartPasteChoiceAction]
    let payload: SmartPastePayload
}

/// Imported files paired with their contextual Universal Action Lens recommendations.
struct IOSPendingActionLens: Equatable, Sendable {
    let urls: [URL]
    let plan: StudioLensPlan
}

/// The iOS composition root: builds `AppServices`, `ConvertModel` and `ConvertIOSScene`, filters tools by `.iOS`,
/// and wires the iOS platform host actions.
@MainActor
@Observable
final class IOSShell {
    let services: AppServices
    let convert: ConvertModel
    let tools: [any Tool]
    /// One scene per tool offered on iOS; the shell knows only `Tool` and `IOSToolScene`.
    let scenes: [AnyIOSToolScene]
    /// On-device application support directory storing queues and local workspace state.
    let storageDirectory: URL
    /// Single root file importer host avoiding iOS SwiftUI sibling `.fileImporter` collisions.
    let fileImporter = FileImporterCoordinator()
    /// Shared drag session tracking outputs dragged across tabs so unsupported tools gray out in real time.
    let dragSession = StudioDragSession()
    /// Tracks pinned favorite tools and recently opened tool pages across the Browse launchpad.
    let toolUsage: ToolUsageStore
    /// Persists pinned and recently used quick presets across Studio Home and Tools Catalog.
    let presetFavorites: StudioPresetFavoritesStore
    /// Controls which optional tools are enabled across Browse and Search without deleting their settings.
    let toolAvailability: ToolAvailabilityStore
    /// In-memory query frequency memory for ranking frequent Search picks first.
    let queryMemory = CommandBarQueryMemoryStore()
    /// Tracks which app version's release highlights the user has seen on this device.
    let highlightsTracker: ReleaseHighlightsTracker
    /// User-selected app appearance (System, Light, or Dark).
    var appearance: AppAppearance {
        didSet {
            guard appearance != oldValue else { return }
            services.defaults.set(appearance.rawValue, forKey: AppAppearance.defaultsKey)
        }
    }
    /// User-selected interface density (Comfortable or Compact).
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
            toolAvailability.applyPreset(selectedWelcomePreset, allToolIDs: scenes.map(\.id))
        }
    }
    /// Unified cross-tool activity model powering the floating studio pill and drawer.
    let globalActivity: StudioGlobalActivityModel
    /// Whether the iOS Settings sheet is presented.
    var isShowingSettings = false
    /// Whether the What’s New release highlights sheet is presented.
    var isShowingWhatsNew = false
    /// Whether the iOS Workflow Recipes sheet is presented.
    var isShowingRecipes = false
    /// Whether the live Diagnostics Console sheet is presented.
    var isShowingDiagnostics = false
    /// Whether the local Mac ↔ iPhone/iPad Continuity Drop sheet is presented.
    var isShowingContinuityDrop = false
    /// Tracks recent output batches across tools so users can quickly share or inspect them.
    let recentOutputs: RecentOutputsStore
    /// Transient top-center toast notification host shared across the iOS shell.
    let toast = StudioToastCenter()
    /// Tool workspaces retained on the shell for smart paste and output chaining.
    let pdfWorkspace: PDFWorkspace
    let audioWorkspace: AudioWorkspace
    let metadataWorkspace: MetadataWorkspace
    let cleanerWorkspace: CleanerWorkspace
    let fileLabWorkspace: FileLabWorkspace
    /// Multi-option clipboard payload waiting for a one-tap tool choice on Studio Home.
    var pendingSmartPaste: PendingSmartPaste?
    /// Imported files awaiting a one-tap tool pick in the Universal Action Lens sheet.
    var pendingActionLens: IOSPendingActionLens?
    /// Local encrypted peer-to-peer Continuity Drop session model.
    @ObservationIgnored lazy var continuityDrop = LocalContinuityDropModel(
        recentOutputs: recentOutputs
    ) { [weak self] received in
        self?.handleContinuityReceived(received)
    }
    /// Where a hand-off should land (the Queue); the root view consumes it once it is showing the tabs, so a
    /// cold launch or the onboarding never loses or interrupts it.
    var handoff = HandoffGate()
    /// Monotonic counter incremented whenever a programmatic route is staged, ensuring repeated routes still fire.
    var routeRevision = 0
    private let backgroundRun: BackgroundRunCoordinator
    private let liveActivity: LiveActivityController
    /// Writes the widget snapshot and pause flag to the App Group when they change, and applies the control's toggle.
    private let widgetSync = WidgetSync()
    @ObservationIgnored private var stagedObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var quickLaunchObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var memoryWarningObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var recordedJobIDs: Set<UUID> = []
    @ObservationIgnored private var hasSeededRecordedJobs = false
    @ObservationIgnored private var jobFinishedDates: [UUID: Date] = [:]
    @ObservationIgnored private var hasSeededGlobalActivity = false
    @ObservationIgnored private var isSyncingWelcomePreset = false
    @ObservationIgnored private var activeWorkspaceTaskIDs: Set<String> = []

    /// Scenes currently enabled by `toolAvailability`, preserving registration order.
    var visibleScenes: [AnyIOSToolScene] {
        scenes.filter { toolAvailability.isEnabled($0.id) }
    }

    init(
        directory: URL = IOSShell.supportDirectory(),
        defaults: UserDefaults = .standard,
        photoStore: any PhotoStore = IOSShell.defaultPhotoStore()
    ) {
        #if DEBUG
            // UI tests of the introduction start from a launch that has never shown it (`-uiTestingFreshOnboarding`).
            if ProcessInfo.processInfo.arguments.contains("-uiTestingFreshOnboarding") {
                defaults.set(false, forKey: IOSOnboarding.completedKey)
            }
        #endif
        _ = SettingsMigrationRunner.run(in: defaults)
        // On iOS a run starts only when the person starts it: it holds a Live Activity and background time.
        // The Mac's auto-start setting, if an earlier build stored one, doesn't apply.
        defaults.removeObject(forKey: SettingsStore.Keys.autoStartQueue)
        let services = AppServices(
            directory: directory, defaults: defaults, photoStore: photoStore,
            assistantClient: AppServices.assistantClient(arguments: ProcessInfo.processInfo.arguments),
            autoStartDefault: false)
        let convert = ConvertModel(services: services)
        self.services = services
        self.convert = convert
        self.storageDirectory = directory
        self.toolUsage = ToolUsageStore(defaults: defaults)
        self.presetFavorites = StudioPresetFavoritesStore(defaults: defaults)
        let toolAvailability = ToolAvailabilityStore(
            defaults: defaults, protectedToolIDs: [convert.tool.id])
        self.toolAvailability = toolAvailability
        self.highlightsTracker = ReleaseHighlightsTracker(defaults: defaults)
        self.appearance = AppAppearance.sanitized(defaults.string(forKey: AppAppearance.defaultsKey))
        self.density = StudioDensity.current(in: defaults)
        self.globalActivity = StudioGlobalActivityModel(linkedActivityLog: services.activityLog)
        let recentOutputs = RecentOutputsStore(defaults: defaults)
        self.recentOutputs = recentOutputs
        let tools = ToolRegistry.tools(
            for: .iOS,
            from: [convert.tool, DocumentTool(), AudioTool(), MetadataTool(), CleanerTool(), FileLabTool()])
        let offered = Set(tools.map(\.id))
        self.tools = tools
        self.selectedWelcomePreset = Self.matchingWelcomePreset(
            toolAvailability: toolAvailability, toolIDs: tools.map(\.id))
        let pdfWorkspace = PDFWorkspace(defaults: defaults, recentOutputs: recentOutputs)
        let audioWorkspace = AudioWorkspace(
            assistantClient: services.assistantClient, recentOutputs: recentOutputs)
        let metadataWorkspace = MetadataWorkspace(
            assistantClient: services.assistantClient, recentOutputs: recentOutputs)
        let cleanerWorkspace = CleanerWorkspace()
        let fileLabWorkspace = FileLabWorkspace(recentOutputs: recentOutputs)
        self.pdfWorkspace = pdfWorkspace
        self.audioWorkspace = audioWorkspace
        self.metadataWorkspace = metadataWorkspace
        self.cleanerWorkspace = cleanerWorkspace
        self.fileLabWorkspace = fileLabWorkspace
        self.scenes = [
            AnyIOSToolScene(ConvertIOSScene(model: convert)),
            AnyIOSToolScene(PDFIOSScene(workspace: pdfWorkspace)),
            AnyIOSToolScene(AudioIOSScene(workspace: audioWorkspace)),
            AnyIOSToolScene(MetadataIOSScene(workspace: metadataWorkspace)),
            AnyIOSToolScene(CleanerIOSScene(workspace: cleanerWorkspace)),
            AnyIOSToolScene(FileLabIOSScene(workspace: fileLabWorkspace)),
        ].filter {
            offered.contains($0.id)
        }
        self.fileImporter.recentOutputsProvider = { [weak self] in
            guard let self else { return [] }
            let nearby = self.continuityDrop.receivedFiles.map(\.url)
            return nearby + self.recentOutputs.allExistingURLs()
        }
        self.backgroundRun = BackgroundRunCoordinator(services: services)
        self.liveActivity = LiveActivityController(services: services)
        services.observeJobs { [weak self] jobs in
            self?.recordCompletedJobs(jobs)
            self?.syncGlobalActivity(jobs: jobs)
        }
        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            AppMemoryPressureBus.postLowMemory()
        }

        var host = ConvertHost()
        host.open = { urls in
            for url in urls {
                UIApplication.shared.open(url)
            }
        }
        host.reveal = { urls in
            IOSFileRevealer().reveal(urls)
        }
        host.showInPhotos = { _ in
            if let url = URL(string: "photos-redirect://") {
                UIApplication.shared.open(url)
            }
        }
        host.openPhotosAccessSettings = {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
        host.openQueue = { [weak self] in
            self?.openQueue()
        }
        host.onEnqueued = { [weak self] feedback in
            self?.handleEnqueueFeedback(feedback)
        }
        convert.host = host
    }

    func start() async {
        startPerformanceProbe()
        startWidgetSync()
        // A job left running by a crash or termination goes back to the queue when the queue loads; its partial
        // output lives in the Work folder, which is swept before anything starts.
        await BackgroundRunCoordinator.sweepWorkFolder()
        await convert.start()
        backgroundRun.start()
        liveActivity.start()
        observeStagedHandoffs()
        observeQuickLaunchNotifications()
        startStagingDirectoryWatch()
        consumeQuickLaunchRoute()
        pickUpStaged()
        let args = ProcessInfo.processInfo.arguments
        let isAutomated = args.contains("-uiTesting") || args.contains("-uiTestingFreshOnboarding")
        if !isAutomated, highlightsTracker.shouldPresentOnLaunch(currentVersion: AppInfo.version) {
            highlightsTracker.markSeen(version: AppInfo.version)
            isShowingWhatsNew = true
        }
    }

    func openSettings() {
        isShowingSettings = true
    }

    func openWhatsNew() {
        highlightsTracker.markSeen(version: AppInfo.version)
        isShowingSettings = false
        isShowingWhatsNew = true
    }

    func openRecipes() {
        isShowingSettings = false
        isShowingRecipes = true
    }

    func openDiagnostics() {
        isShowingSettings = false
        isShowingDiagnostics = true
    }

    func openContinuityDrop() {
        isShowingSettings = false
        isShowingContinuityDrop = true
    }

    func handleContinuityReceived(_ received: ContinuityReceivedFile) {
        isShowingContinuityDrop = false
        let url = received.url
        Task { await routeImportedFiles([url]) }
    }

    /// Reads the system pasteboard and either routes single-intent content directly or presents quick-pick options.
    func smartPasteFromClipboard() {
        let pasteboard = UIPasteboard.general
        let rawURLs: [URL]
        if pasteboard.hasURLs {
            rawURLs = pasteboard.urls ?? (pasteboard.url.map { [$0] } ?? [])
        } else {
            rawURLs = []
        }

        var fileURLs = rawURLs.filter(\.isFileURL)
        let hasImage = pasteboard.hasImages
        if fileURLs.isEmpty, hasImage, let stagedImage = stageClipboardImage(from: pasteboard) {
            fileURLs = [stagedImage]
        }

        let text: String?
        if pasteboard.hasStrings, let string = pasteboard.string {
            text = string
        } else {
            text = rawURLs.first(where: { !$0.isFileURL })?.absoluteString
        }

        let decision = SmartPasteClassifier.classify(urls: fileURLs, text: text, hasImage: hasImage)
        switch decision {
        case .empty:
            pendingSmartPaste = nil
            toast.show("Clipboard is empty", systemImage: "clipboard", tint: .secondary)

        case .direct(let destination):
            pendingSmartPaste = nil
            switch destination {
            case .devUtils(let pastedText):
                populateDevUtils(with: pastedText)
                stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.devUtils.id))
                toast.show(
                    "Opened in Dev Utils",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    tint: .orange
                )

            case .qrStudio:
                stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.qrStudio.id))
                toast.show("Opened in QR Studio", systemImage: "qrcode.viewfinder", tint: .teal)

            case .fileLabVault(let url):
                fileLabWorkspace.receive(urls: [url], action: .archive)
                stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archive.id))
                toast.show("Opened in Vault", systemImage: "archivebox.fill", tint: .indigo)

            case .archivePeek(let url):
                fileLabWorkspace.receive(urls: [url], action: .archivePeek)
                stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archivePeek.id))
                toast.show("Opened in Archive Peek & Extract", systemImage: "doc.zipper", tint: .indigo)

            case .dataTable(let url):
                fileLabWorkspace.receive(urls: [url], action: .dataTable)
                stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.dataTable.id))
                toast.show("Opened in Data Table Studio", systemImage: "tablecells.badge.ellipsis", tint: .teal)

            case .checksumManifest(let url):
                receiveChecksumManifestURLs([url])
                stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.checksumManifest.id))
                toast.show("Opened in Folder Checksum Manifest", systemImage: "checkmark.seal.fill", tint: .green)
            }

        case .choose(let summary, let options, let payload):
            pendingSmartPaste = PendingSmartPaste(summary: summary, options: options, payload: payload)
        }
    }

    /// Executes a chosen smart paste action, clearing the picker strip and routing payload to the target workspace.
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
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .imageStudio)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.imageStudio.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .batchResize:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .batchResize)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.batchResize.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .watermarkFrame:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .watermarkFrame)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.watermarkFrame.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .colorPalette:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .colorPalette)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.colorPalette.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .videoCrop:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .videoCrop)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.videoCrop.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .videoStoryboard:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .videoStoryboard)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.videoStoryboard.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .mediaStudio:
            if !files.isEmpty {
                Task { await routeImportedFiles(files) }
            } else {
                stageRoute(ToolRoute(toolID: convert.tool.id))
            }
            toast.show("Sent to \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .pdfCompress:
            if !files.isEmpty {
                pdfWorkspace.receive(PDFServiceRequest(action: .compress, urls: files))
            }
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.compress.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .pdfMerge:
            if !files.isEmpty {
                pdfWorkspace.receive(PDFServiceRequest(action: .merge, urls: files))
            }
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.merge.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .pdfOrganize:
            if !files.isEmpty {
                pdfWorkspace.receive(PDFServiceRequest(action: .organize, urls: files))
            }
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.organize.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .pdfBatchOCR:
            if !files.isEmpty {
                pdfWorkspace.receive(PDFServiceRequest(action: .batchOCR, urls: files))
            }
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.batchOCR.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .extractTables:
            if !files.isEmpty {
                pdfWorkspace.receive(PDFServiceRequest(action: .extractTables, urls: files))
            }
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.extractTables.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .outlineEditor:
            if !files.isEmpty {
                pdfWorkspace.receive(PDFServiceRequest(action: .outlineEditor, urls: files))
            }
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.outlineEditor.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .stripMetadata:
            if !files.isEmpty {
                metadataWorkspace.receive(urls: files, action: .scrub)
            }
            stageRoute(ToolRoute(toolID: MetadataTool().id, page: MetadataAction.scrub.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .archivePeek:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .archivePeek)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archivePeek.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .cleanArchive:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .archive)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archive.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .continuityDrop:
            if !files.isEmpty {
                continuityDrop.addFiles(files)
            }
            openContinuityDrop()
            toast.show("Sent to \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .devUtils:
            if let text {
                populateDevUtils(with: text)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.devUtils.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: action.tint)

        case .qrStudio:
            if !files.isEmpty {
                fileLabWorkspace.receive(urls: files, action: .qrStudio)
            }
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.qrStudio.id))
            toast.show("Opened in QR Studio", systemImage: "qrcode.viewfinder", tint: .teal)
        }
    }

    /// Forwards finished output files into a downstream studio tool or Continuity Drop.
    func chainOutputs(_ urls: [URL], to target: StudioOutputChainTarget) {
        let validURLs = urls.filter(\.isFileURL)
        guard !validURLs.isEmpty else { return }

        switch target {
        case .stripMetadata:
            metadataWorkspace.receive(urls: validURLs, action: .scrub)
            stageRoute(ToolRoute(toolID: MetadataTool().id, page: MetadataAction.scrub.id))

        case .mediaStudio:
            Task { await routeImportedFiles(validURLs) }

        case .watermarkFrame:
            fileLabWorkspace.receive(urls: validURLs, action: .watermarkFrame)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.watermarkFrame.id))

        case .extractTables:
            pdfWorkspace.receive(PDFServiceRequest(action: .extractTables, urls: validURLs))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.extractTables.id))

        case .outlineEditor:
            pdfWorkspace.receive(PDFServiceRequest(action: .outlineEditor, urls: validURLs))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.outlineEditor.id))

        case .archivePeek:
            fileLabWorkspace.receive(urls: validURLs, action: .archivePeek)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archivePeek.id))

        case .dataTable:
            fileLabWorkspace.receive(urls: validURLs, action: .dataTable)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.dataTable.id))

        case .checksumManifest:
            receiveChecksumManifestURLs(validURLs)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.checksumManifest.id))

        case .cleanArchive:
            fileLabWorkspace.receive(urls: validURLs, action: .archive)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archive.id))

        case .continuityDrop:
            continuityDrop.addFiles(validURLs)
            openContinuityDrop()

        case .dropShelf:
            return
        }

        toast.show("Sent to \(target.title)", systemImage: target.systemImage, tint: target.tint)
    }

    /// Stages security-scoped imported files off the main actor and presents the Universal Action Lens sheet.
    func presentActionLens(for urls: [URL]) {
        let validURLs = urls.filter(\.isFileURL)
        guard !validURLs.isEmpty else { return }
        Task { [weak self] in
            let staged = await Task.detached(priority: .userInitiated) {
                Self.stageImportedFiles(validURLs)
            }.value
            let resolved = staged.isEmpty ? validURLs : staged
            guard !resolved.isEmpty else { return }
            let plan = StudioUniversalActionLensEngine.plan(for: resolved, includeMacShelf: false)
            guard !plan.suggestions.isEmpty else {
                await self?.routeImportedFiles(resolved)
                return
            }
            self?.pendingActionLens = IOSPendingActionLens(urls: resolved, plan: plan)
        }
    }

    /// Routes the staged Action Lens files into the chosen studio action, dismisses the sheet, and posts a toast.
    func executeActionLens(_ kind: StudioLensActionKind) {
        guard let pending = pendingActionLens else { return }
        pendingActionLens = nil

        let files = pending.urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }

        switch kind {
        case .mediaOptimize:
            Task { await routeImportedFiles(files) }
            toast.show("Sent to \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .videoCrop:
            fileLabWorkspace.receive(urls: files, action: .videoCrop)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.videoCrop.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .videoStoryboard:
            fileLabWorkspace.receive(urls: files, action: .videoStoryboard)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.videoStoryboard.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .imageStudio:
            fileLabWorkspace.receive(urls: files, action: .imageStudio)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.imageStudio.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .batchResize:
            fileLabWorkspace.receive(urls: files, action: .batchResize)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.batchResize.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .exifFrameWatermark:
            fileLabWorkspace.receive(urls: files, action: .watermarkFrame)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.watermarkFrame.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .colorPalette:
            fileLabWorkspace.receive(urls: files, action: .colorPalette)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.colorPalette.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .photoCollage:
            fileLabWorkspace.receive(urls: files, action: .photoCollage)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.photoCollage.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .pdfCompress:
            pdfWorkspace.receive(PDFServiceRequest(action: .compress, urls: files))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.compress.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .pdfMerge:
            pdfWorkspace.receive(PDFServiceRequest(action: .merge, urls: files))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.merge.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .pdfOrganize:
            pdfWorkspace.receive(PDFServiceRequest(action: .organize, urls: files))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.organize.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .pdfBatchOCR:
            pdfWorkspace.receive(PDFServiceRequest(action: .batchOCR, urls: files))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.batchOCR.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .pdfFillForm:
            pdfWorkspace.receive(PDFServiceRequest(action: .fillForm, urls: files))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.fillForm.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .extractPDFTables:
            pdfWorkspace.receive(PDFServiceRequest(action: .extractTables, urls: files))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.extractTables.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .editPDFOutline:
            pdfWorkspace.receive(PDFServiceRequest(action: .outlineEditor, urls: files))
            stageRoute(ToolRoute(toolID: DocumentTool().id, page: PDFAction.outlineEditor.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .stripMetadata:
            metadataWorkspace.receive(urls: files, action: .scrub)
            stageRoute(ToolRoute(toolID: MetadataTool().id, page: MetadataAction.scrub.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .specMatrix:
            metadataWorkspace.receive(urls: files, action: .specMatrix)
            stageRoute(ToolRoute(toolID: MetadataTool().id, page: MetadataAction.specMatrix.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .archivePeek:
            fileLabWorkspace.receive(urls: files, action: .archivePeek)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archivePeek.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .dataTable:
            fileLabWorkspace.receive(urls: files, action: .dataTable)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.dataTable.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .checksum:
            fileLabWorkspace.receive(urls: files, action: .checksum)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.checksum.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .checksumManifest:
            receiveChecksumManifestURLs(files)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.checksumManifest.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .cleanArchive:
            fileLabWorkspace.receive(urls: files, action: .archive)
            stageRoute(ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archive.id))
            toast.show("Opened in \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .continuityDrop:
            continuityDrop.addFiles(files)
            openContinuityDrop()
            toast.show("Sent to \(kind.title)", systemImage: kind.systemImage, tint: kind.tint)

        case .dropShelf:
            continuityDrop.addFiles(files)
            openContinuityDrop()
            toast.show("Sent to Continuity Drop", systemImage: "antenna.radiowaves.left.and.right", tint: .teal)
        }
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
            fileLabWorkspace.receive(urls: [folderURL], action: .checksumManifest)
        }
        if let manifestURL {
            fileLabWorkspace.checksumManifest.selectManifest(manifestURL)
        }
    }

    /// Resolves a saved preset into a navigable `(toolID, page)` route, remapping FileLab pages if needed.
    func route(for preset: StudioSavedPreset) -> ToolRoute {
        if let page = preset.page,
            preset.toolID == convert.tool.id,
            FileLabAction(rawValue: page) != nil
        {
            return ToolRoute(toolID: FileLabTool().id, page: page)
        }
        return ToolRoute(toolID: preset.toolID, page: preset.page)
    }

    /// Records usage of a saved preset and navigates straight to its `(toolID, page)` destination.
    func openPreset(_ preset: StudioSavedPreset) {
        presetFavorites.recordUse(id: preset.id)
        stageRoute(route(for: preset))
    }

    /// Navigates straight to the Queue page in the Tools tab.
    func openQueue() {
        stageRoute(ToolRoute(toolID: convert.tool.id, page: IOSPage.queue.rawValue))
    }

    /// Shows an authoritative toast after an enqueue attempt completes, offering 1-tap Queue navigation when waiting.
    private func handleEnqueueFeedback(_ feedback: ConvertEnqueueFeedback) {
        let systemImage: String
        let tint: Color
        if feedback.addedCount > 0 {
            systemImage = feedback.startedImmediately ? "bolt.circle.fill" : "plus.circle.fill"
            tint = feedback.startedImmediately ? .green : .blue
        } else if feedback.alreadyQueued > 0 {
            systemImage = "clock.fill"
            tint = .orange
        } else {
            systemImage = "exclamationmark.circle.fill"
            tint = .orange
        }

        let showsAction = feedback.showsViewQueueAction && !feedback.startedImmediately
        let action: (@MainActor @Sendable () -> Void)? =
            showsAction ? { @MainActor [weak self] in self?.openQueue() } : nil
        toast.show(
            feedback.toastTitle,
            systemImage: systemImage,
            tint: tint,
            duration: .seconds(3.5),
            actionLabel: showsAction ? "View Queue" : nil,
            onAction: action
        )
    }

    /// Resets transient state of a tool page after the user navigates back out of it on iOS.
    func resetToolPage(_ route: ToolRoute) {
        guard route.page != nil, let scene = scenes.first(where: { $0.id == route.toolID }) else { return }
        scene.reset(page: route.page)
    }

    /// Validates and delivers dragged output files directly into a specific target tool or sub-action.
    @discardableResult
    func deliverDroppedFiles(_ urls: [URL], to route: ToolRoute) -> Bool {
        let validURLs = urls.filter(\.isFileURL)
        dragSession.end()
        guard !validURLs.isEmpty else { return false }
        guard StudioToolInputCompatibility.supports(urls: validURLs, toolID: route.toolID, page: route.page) else {
            StudioHaptics.warning()
            toast.show("This tool doesn’t support that file type", systemImage: "nosign", tint: .orange)
            return false
        }

        StudioHaptics.success()
        Task { [weak self] in
            let staged = await Task.detached(priority: .userInitiated) {
                Self.stageImportedFiles(validURLs)
            }.value
            let resolved = staged.isEmpty ? validURLs : staged
            guard let self, !resolved.isEmpty else { return }
            self.routeValidatedDrop(resolved, to: route)
        }
        return true
    }

    private func routeValidatedDrop(_ files: [URL], to route: ToolRoute) {
        let targetToolID = route.toolID
        if targetToolID == convert.tool.id {
            if route.page == IOSPage.files.rawValue {
                convert.addFiles(files)
                stageRoute(route)
            } else {
                Task { await routeImportedFiles(files) }
            }
            toast.show("Opened in Library", systemImage: "arrow.down.circle.fill", tint: .blue)
            return
        }

        if targetToolID == DocumentTool().id {
            let action: PDFAction
            if let page = route.page, let matched = PDFAction(rawValue: page) {
                action = matched
            } else if files.allSatisfy({
                StudioToolInputCompatibility.supports(
                    urls: [$0], toolID: targetToolID, page: PDFAction.imagesToPDF.id
                )
            }) {
                action = .imagesToPDF
            } else if files.allSatisfy({
                StudioToolInputCompatibility.supports(
                    urls: [$0], toolID: targetToolID, page: PDFAction.docToPDF.id
                )
            }) {
                action = .docToPDF
            } else {
                action = files.count >= 2 ? .merge : .compress
            }
            pdfWorkspace.receive(PDFServiceRequest(action: action, urls: files))
            stageRoute(ToolRoute(toolID: targetToolID, page: action.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: .orange)
            return
        }

        if targetToolID == AudioTool().id {
            let action = route.page.flatMap(AudioAction.init(rawValue:)) ?? .transcribe
            audioWorkspace.receive(urls: files, action: action)
            stageRoute(ToolRoute(toolID: targetToolID, page: action.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: .teal)
            return
        }

        if targetToolID == MetadataTool().id {
            let action = route.page.flatMap(MetadataAction.init(rawValue:)) ?? .scrub
            metadataWorkspace.receive(urls: files, action: action)
            stageRoute(ToolRoute(toolID: targetToolID, page: action.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: .green)
            return
        }

        if targetToolID == CleanerTool().id {
            let action = route.page.flatMap { CleanerAction.from(page: $0) } ?? .duplicates
            cleanerWorkspace.receive(urls: files, action: action)
            stageRoute(ToolRoute(toolID: targetToolID, page: action.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: .pink)
            return
        }

        if targetToolID == FileLabTool().id {
            let action = route.page.flatMap(FileLabAction.init(rawValue:)) ?? .archive
            if action == .checksumManifest {
                receiveChecksumManifestURLs(files)
            } else if action == .devUtils, let first = files.first,
                let text = try? String(contentsOf: first, encoding: .utf8)
            {
                populateDevUtils(with: text)
            } else {
                fileLabWorkspace.receive(urls: files, action: action)
            }
            stageRoute(ToolRoute(toolID: targetToolID, page: action.id))
            toast.show("Opened in \(action.title)", systemImage: action.systemImage, tint: .indigo)
        }
    }

    private func stageRoute(_ route: ToolRoute) {
        guard scenes.contains(where: { $0.id == route.toolID }) else { return }
        handoff.stage(route)
        routeRevision &+= 1
        toolUsage.recordLaunch(toolID: route.toolID, page: route.page)
    }

    private func stageClipboardImage(from pasteboard: UIPasteboard) -> URL? {
        guard let image = pasteboard.image, let pngData = image.pngData() else {
            return nil
        }
        let destination = URL.temporaryDirectory.appending(
            path: "smart-paste-\(UUID().uuidString).png"
        )
        do {
            try pngData.write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }

    private func populateDevUtils(with text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
        {
            fileLabWorkspace.devUtils.selectMode(.json)
            fileLabWorkspace.devUtils.paste(trimmed)
        } else if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            trimmed.split(separator: ".", omittingEmptySubsequences: false).count == 3
        {
            fileLabWorkspace.devUtils.selectMode(.jwt)
            fileLabWorkspace.devUtils.paste(trimmed)
        } else {
            fileLabWorkspace.devUtils.inputText = text
        }
    }

    /// Builds a privacy-redacted offline diagnostics report for sharing or copying in Settings.
    func buildDiagnosticsReport(redactUserPaths: Bool = true) async -> String {
        let errors = await services.errorLog.entries()
        let activities = services.activityLog.entries
        let enabledIDs = visibleScenes.map(\.id)
        let disabledIDs = scenes.map(\.id).filter { !toolAvailability.isEnabled($0) }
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
        services.speed = services.settings.speed
        convert.applyDefaultAdvancedOptions()
        convert.applyDefaultSaveLocation()
    }

    private func syncWelcomePresetFromAvailability() {
        let matched = Self.matchingWelcomePreset(
            toolAvailability: toolAvailability, toolIDs: scenes.map(\.id))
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
                expectedDisabled =
                    allIDs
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

    private func syncGlobalActivity(jobs: [Job]) {
        let isPaused = services.queuePause.isPaused
        let pauseStatus = services.queuePause.statusText
        let isInitialSeed = !hasSeededGlobalActivity
        hasSeededGlobalActivity = true

        let activeIDs = Set(jobs.map(\.id))
        jobFinishedDates = jobFinishedDates.filter { activeIDs.contains($0.key) }

        let mapped: [StudioGlobalTask] = jobs.map { job in
            let state: StudioTaskState
            let detail: String?
            let progress: Double?
            let outputURLs: [URL]

            switch job.state {
            case .queued:
                state = isPaused ? .paused : .running
                detail = isPaused ? (pauseStatus ?? "Paused") : "Waiting in queue"
                progress = nil
                outputURLs = []
            case .running(let value):
                state = .running
                detail = job.phase
                progress = value
                outputURLs = []
            case .completed(let outcome):
                state = .completed
                detail =
                    outcome.savedBytes > 0
                    ? "Saved \(ByteFormat.string(outcome.savedBytes))"
                    : "Completed"
                progress = 1.0
                outputURLs = outcome.output.isFileURL ? [outcome.output] : []
            case .keptAsIs(let reason, _):
                state = .completed
                detail = reason
                progress = 1.0
                outputURLs = []
            case .failed(let reason, _):
                state = .failed
                detail = reason
                progress = nil
                outputURLs = []
            }

            let timestamp: Date
            if state.isFinished {
                if let recorded = jobFinishedDates[job.id] {
                    timestamp = recorded
                } else {
                    let resolved = isInitialSeed ? job.createdAt : Date.now
                    jobFinishedDates[job.id] = resolved
                    timestamp = resolved
                }
            } else {
                jobFinishedDates.removeValue(forKey: job.id)
                timestamp = job.createdAt
            }

            return StudioGlobalTask(
                id: job.id.uuidString,
                source: StudioGlobalActivityModel.queueSource,
                title: job.displayName,
                detail: detail,
                progress: progress,
                state: state,
                outputURLs: outputURLs,
                timestamp: timestamp
            )
        }

        globalActivity.syncQueueTasks(mapped, isPaused: services.isQueuePaused)
    }

    /// Snapshot of active non-queue studio work across tool workspaces and Continuity Drop.
    struct WorkspaceActivitySnapshot: Equatable {
        let pdfWorking: Bool
        let audioWorking: Bool
        let fileLabWorking: Bool
        let cleanerWorking: Bool
        let metadataWorking: Bool
        let continuityActiveCount: Int
        let continuityProgressPercent: Int?
    }

    /// Observable snapshot read by `IOSRootView` to push non-queue tool progress into `globalActivity`.
    var workspaceActivitySnapshot: WorkspaceActivitySnapshot {
        let activeTransfers = continuityDrop.transfers.filter { !$0.isFinished }
        let transferFractions = activeTransfers.compactMap { transfer -> Double? in
            if case .transferring(let fraction) = transfer.status {
                return fraction
            }
            return nil
        }
        let averagePercent: Int?
        if transferFractions.isEmpty {
            averagePercent = nil
        } else {
            let average = transferFractions.reduce(0, +) / Double(transferFractions.count)
            averagePercent = Int((average * 100).rounded())
        }
        return WorkspaceActivitySnapshot(
            pdfWorking: pdfWorkspace.hasWork,
            audioWorking: audioWorkspace.hasWork,
            fileLabWorking: fileLabWorkspace.hasWork,
            cleanerWorking: cleanerWorkspace.hasWork,
            metadataWorking: metadataWorkspace.hasWork,
            continuityActiveCount: activeTransfers.count,
            continuityProgressPercent: averagePercent
        )
    }

    /// Mirrors live work from PDF, Audio, File Lab, Clean & Dedupe, Privacy & Files, and Continuity Drop into
    /// `globalActivity` so the floating Activity Pill surfaces every active offline operation.
    func syncWorkspaceActivity() {
        let snapshot = workspaceActivitySnapshot
        syncWorkspaceTask(
            id: "workspace.pdf",
            source: "Documents",
            title: "Processing PDF",
            detail: "Working offline",
            isActive: snapshot.pdfWorking
        )
        syncWorkspaceTask(
            id: "workspace.audio",
            source: "Audio",
            title: "Processing Audio",
            detail: "Working offline",
            isActive: snapshot.audioWorking
        )
        syncWorkspaceTask(
            id: "workspace.filelab",
            source: "File Lab",
            title: "Processing Files",
            detail: "Working offline",
            isActive: snapshot.fileLabWorking
        )
        syncWorkspaceTask(
            id: "workspace.cleaner",
            source: "Clean & Dedupe",
            title: "Scanning Storage",
            detail: "Working offline",
            isActive: snapshot.cleanerWorking
        )
        syncWorkspaceTask(
            id: "workspace.metadata",
            source: "Privacy & Files",
            title: "Updating Metadata",
            detail: "Working offline",
            isActive: snapshot.metadataWorking
        )
        let transferDetail =
            snapshot.continuityActiveCount == 1
            ? "1 nearby transfer"
            : "\(snapshot.continuityActiveCount) nearby transfers"
        let transferProgress = snapshot.continuityProgressPercent.map { Double($0) / 100.0 }
        syncWorkspaceTask(
            id: "workspace.continuity",
            source: "Continuity Drop",
            title: "Transferring Files",
            detail: transferDetail,
            progress: transferProgress,
            isActive: snapshot.continuityActiveCount > 0
        )
    }

    private func syncWorkspaceTask(
        id: String,
        source: String,
        title: String,
        detail: String,
        progress: Double? = nil,
        isActive: Bool
    ) {
        if isActive {
            activeWorkspaceTaskIDs.insert(id)
            globalActivity.upsertTask(
                StudioGlobalTask(
                    id: id,
                    source: source,
                    title: title,
                    detail: detail,
                    progress: progress,
                    state: .running
                )
            )
        } else if activeWorkspaceTaskIDs.remove(id) != nil {
            globalActivity.upsertTask(
                StudioGlobalTask(
                    id: id,
                    source: source,
                    title: title,
                    detail: "Completed",
                    progress: 1.0,
                    state: .completed,
                    timestamp: .now
                )
            )
        }
    }

    private func observeStagedHandoffs() {
        guard stagedObserver == nil else { return }
        stagedObserver = NotificationCenter.default.addObserver(
            forName: StagedPickup.didStageNotification, object: StagedPickup.shared, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyPendingIntentOptions()
                self?.pickUpStaged()
            }
        }
    }

    private func observeQuickLaunchNotifications() {
        guard quickLaunchObserver == nil else { return }
        quickLaunchObserver = NotificationCenter.default.addObserver(
            forName: OpenStudioToolIntent.didRequestRouteNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let fallback = notification.object as? ToolRoute
            Task { @MainActor [weak self] in
                self?.handleQuickLaunchNotification(fallback: fallback)
            }
        }
    }

    private func handleQuickLaunchNotification(fallback: ToolRoute?) {
        if consumeQuickLaunchRoute() { return }
        guard let fallback, scenes.contains(where: { $0.id == fallback.toolID }) else { return }
        handoff.stage(fallback)
        toolUsage.recordLaunch(toolID: fallback.toolID, page: fallback.page)
    }

    private func applyPendingIntentOptions() {
        guard let options = StagedPickup.shared.consumePendingOptions() else { return }
        if let preset = options.preset {
            convert.preset = preset
        }
        if options.sourceName != nil || options.resolutionName != nil || options.dateRangeName != nil {
            let route = ToolRoute(toolID: convert.tool.id, page: IOSPage.photos.rawValue)
            handoff.stage(route)
            toolUsage.recordLaunch(toolID: route.toolID, page: route.page)
        }
    }

    /// The app is the writer of the widget's snapshot: it writes on every queue change and every pause change, and
    /// the widget reloads only when a value changed. The control's toggle comes back as a pause change.
    private func startWidgetSync() {
        let services = services
        let sync = widgetSync
        // The control may have toggled the shared flag while the app wasn't running: it wins over the app's own
        // value, and must be read before the first sync writes the app's value over it.
        let launchPaused = sync.launchPauseState(appPaused: services.isQueuePaused)
        if launchPaused != services.isQueuePaused {
            services.isQueuePaused = launchPaused
            // `start()` resumes the queue only when it isn't paused; a pause has to reach the queue itself.
            if launchPaused { services.send { await $0.pause() } }
        }
        sync.sync(activity: services.activity, isPausedByUser: services.isQueuePaused)
        services.observeJobs { [weak services] _ in
            guard let services else { return }
            sync.sync(activity: services.activity, isPausedByUser: services.isQueuePaused)
        }
        trackPause()
        sync.startObserving { [weak services] paused in
            guard let services, services.isQueuePaused != paused else { return }
            services.isQueuePaused = paused
            services.send { queue in
                if paused { await queue.pause() } else { await queue.resume() }
            }
        }
    }

    private func trackPause() {
        withObservationTracking {
            _ = services.isQueuePaused
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                widgetSync.sync(activity: services.activity, isPausedByUser: services.isQueuePaused)
                syncGlobalActivity(jobs: services.jobs)
                trackPause()
            }
        }
    }

    /// Asks for Photos access (the onboarding's Photos screen); the system sheet shows only the first time.
    func requestPhotosAccess() async {
        await convert.photos.requestAccess()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            // Re-check Apple Intelligence availability and Photos access when returning to the foreground.
            convert.assistant.availability.refresh()
            Task { await convert.photos.start() }
            startStagingDirectoryWatch()
            consumeQuickLaunchRoute()
            pickUpStaged()
        case .background:
            dragSession.end()
            StagedPickup.shared.stopWatchingDirectory()
        default:
            break
        }
    }

    private func startStagingDirectoryWatch() {
        StagedPickup.shared.startWatchingDirectory { [weak self] in
            self?.pickUpStaged()
        }
    }

    /// Consumes a one-shot tool route written by a Control Center button or App Intent.
    @discardableResult
    func consumeQuickLaunchRoute() -> Bool {
        guard let route = SharedQuickLaunchStore()?.consume(),
            scenes.contains(where: { $0.id == route.toolID })
        else { return false }
        handoff.stage(ToolRoute(toolID: route.toolID, page: route.page))
        toolUsage.recordLaunch(toolID: route.toolID, page: route.page)
        return true
    }

    /// Handles a `studio-launch://` deep link from a Home Screen widget, Lock Screen widget, or external shortcut.
    func handleQuickLaunchURL(_ url: URL) {
        if let target = StudioQuickLaunchLink.target(from: url) {
            switch target {
            case .continuityDrop:
                openContinuityDrop()
            case .recipes:
                openRecipes()
            case .scanDocument, .photosHygiene, .videoCrop, .pdfOCR:
                stageRoute(ToolRoute(toolID: target.toolID, page: target.page))
            }
            return
        }

        if let route = Self.resolveDirectLaunchRoute(from: url) {
            stageRoute(route)
        }
    }

    /// Resolves direct `studio-launch://` routes such as `studio-launch://pdf/extractTables` or
    /// `studio-launch://filelab/archive-peek`.
    nonisolated static func resolveDirectLaunchRoute(from url: URL) -> ToolRoute? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme == StudioQuickLaunchLink.scheme
        else {
            return nil
        }

        let pathSegments = components.path
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty }

        if components.host == StudioQuickLaunchLink.host {
            if let queryTarget = components.queryItems?
                .first(where: { $0.name == StudioQuickLaunchLink.targetQueryName })?.value
            {
                return directLaunchRoute(forKey: queryTarget)
            }
            if pathSegments.count == 2 {
                return directLaunchRoute(forKey: "\(pathSegments[0])/\(pathSegments[1])")
            }
            return nil
        }

        guard let host = components.host, pathSegments.count == 1 else {
            return nil
        }
        return directLaunchRoute(forKey: "\(host)/\(pathSegments[0])")
    }

    private nonisolated static func directLaunchRoute(forKey key: String) -> ToolRoute? {
        switch key {
        case "pdf/extractTables", "extractTables":
            return ToolRoute(toolID: DocumentTool().id, page: PDFAction.extractTables.id)
        case "pdf/outlineEditor", "outlineEditor":
            return ToolRoute(toolID: DocumentTool().id, page: PDFAction.outlineEditor.id)
        case "filelab/watermark-frame", "watermark-frame", "watermarkFrame":
            return ToolRoute(toolID: FileLabTool().id, page: FileLabAction.watermarkFrame.id)
        case "filelab/archive-peek", "archive-peek", "archivePeek":
            return ToolRoute(toolID: FileLabTool().id, page: FileLabAction.archivePeek.id)
        case "filelab/data-table", "data-table", "dataTable":
            return ToolRoute(toolID: FileLabTool().id, page: FileLabAction.dataTable.id)
        case "filelab/checksum-manifest", "checksum-manifest", "checksumManifest":
            return ToolRoute(toolID: FileLabTool().id, page: FileLabAction.checksumManifest.id)
        default:
            return nil
        }
    }

    /// Stages security-scoped imported files off the main actor, partitions them by media kind, and routes them into
    /// the matching tool scene in one tap.
    func routeImportedFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        let partition = await Task.detached(priority: .userInitiated) {
            let staged = Self.stageImportedFiles(urls)
            return UniversalDropClassifier.partition(staged)
        }.value
        deliver(partition: partition)
    }

    private nonisolated static func stageImportedFiles(_ urls: [URL]) -> [URL] {
        let importRoot = FileManager.default.temporaryDirectory.appending(
            path: "quick-import", directoryHint: .isDirectory
        )
        let normalizedRoot = importRoot.standardizedFileURL.path(percentEncoded: false)
        let store = StagedInputs(directory: importRoot)
        var staged: [URL] = []
        for url in urls {
            let normalizedURL = url.standardizedFileURL.path(percentEncoded: false)
            if normalizedURL.hasPrefix(normalizedRoot + "/"),
                FileManager.default.fileExists(atPath: normalizedURL)
            {
                staged.append(url)
                continue
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard !StagedInputs.isSymbolicLink(url) else { continue }
            if let copied = try? store.stage(copying: url) {
                staged.append(copied)
            }
        }
        return staged
    }

    /// Picks up files the share extension or App Intent staged in the App Group, and routes them to the matching tool.
    func pickUpStaged() {
        Task { [weak self, services] in
            let deliverInputs: ([MediaInput]) -> Void = { [weak self] inputs in
                let urls = inputs.compactMap { input -> URL? in
                    if case .file(let url) = input { return url }
                    return nil
                }
                guard !urls.isEmpty else { return }
                Task { [weak self] in
                    let partition = await Task.detached(priority: .userInitiated) {
                        UniversalDropClassifier.partition(urls)
                    }.value
                    self?.deliver(partition: partition)
                }
            }
            #if DEBUG
                if let store = IOSShell.testHandoffStore() {
                    _ = await StagedPickup.shared.pickUp(into: deliverInputs, services: services, store: store)
                    return
                }
            #endif
            _ = await StagedPickup.shared.pickUp(into: deliverInputs, services: services)
        }
    }

    private func deliver(partition: UniversalDropPartition) {
        var primaryRoute: ToolRoute?
        if !partition.convertibleMedia.isEmpty,
            let scene = scenes.first(where: { $0.tool.accepts(.file(partition.convertibleMedia[0])) })
        {
            scene.receive(partition.convertibleMedia.map(MediaInput.file))
            primaryRoute = ToolRoute(toolID: scene.id, page: IOSPage.queue.rawValue)
        }
        if !partition.pdfs.isEmpty,
            let pdfScene = scenes.first(where: { $0.id == DocumentTool().id })
        {
            pdfScene.receive(partition.pdfs.map(MediaInput.file))
            let action: PDFAction = partition.pdfs.count >= 2 ? .merge : .compress
            primaryRoute = primaryRoute ?? ToolRoute(toolID: pdfScene.id, page: action.id)
        }
        if !partition.audio.isEmpty,
            let audioScene = scenes.first(where: { $0.id == AudioTool().id })
        {
            audioScene.receive(partition.audio.map(MediaInput.file))
            primaryRoute = primaryRoute ?? ToolRoute(toolID: audioScene.id, page: AudioAction.transcribe.id)
        }
        if let primaryRoute {
            handoff.stage(primaryRoute)
            toolUsage.recordLaunch(toolID: primaryRoute.toolID, page: primaryRoute.page)
        }
    }

    #if DEBUG
        /// UI tests stage a hand-off into this folder (`-uiTestingHandoff <folder>`) instead of the App Group, which a
        /// test process can't reach; the pickup is the same code path.
        nonisolated static func testHandoffStore() -> StagedInputs? {
            LaunchArguments.value(of: "-uiTestingHandoff", in: ProcessInfo.processInfo.arguments).map {
                StagedInputs(directory: URL(filePath: $0, directoryHint: .isDirectory))
            }
        }

        /// With `-uiTestingProbe <file>`, samples this process's memory and CPU into that file for performance tests.
        private func startPerformanceProbe() {
            guard
                let path = LaunchArguments.value(of: "-uiTestingProbe", in: ProcessInfo.processInfo.arguments)
            else { return }
            PerformanceProbe.shared.start(writingTo: URL(filePath: path))
        }
    #else
        private func startPerformanceProbe() {}
    #endif

    /// The real library, or in a Debug build with `-uiTestingFakePhotos <count>` a synthetic one of that many videos
    /// (the scroll performance test).
    nonisolated static func defaultPhotoStore() -> any PhotoStore {
        #if DEBUG
            if let count = LaunchArguments.value(of: "-uiTestingFakePhotos", in: ProcessInfo.processInfo.arguments)
                .flatMap(Int.init), count > 0
            {
                return SyntheticPhotoStore(count: count)
            }
        #endif
        return PhotoKitStore()
    }

    nonisolated static func supportDirectory() -> URL {
        #if DEBUG
            if let folder = LaunchArguments.value(of: "-uiTesting", in: ProcessInfo.processInfo.arguments) {
                // "@tmp": a folder in the app's own temporary directory, for a run on a device, where the test
                // runner's folders are out of the app's reach.
                if folder == "@tmp" {
                    return FileManager.default.temporaryDirectory.appending(
                        path: "ui-support", directoryHint: .isDirectory)
                }
                return URL(filePath: folder, directoryHint: .isDirectory)
            }
        #endif
        return AppServices.supportDirectory(bundleIdentifier: Bundle.main.bundleIdentifier)
    }
}
