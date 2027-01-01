import AppCore
import AppServices
import AppUI
import Assistant
import Foundation
import LocalLibrary
import MediaEngine
import Observation
import PhotosLibrary

/// Outcome of an enqueue attempt, emitted once the queue accepts or skips items so the shell can show feedback.
public struct ConvertEnqueueFeedback: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let addedCount: Int
    public let startedImmediately: Bool
    public let alreadyQueued: Int
    public let unreadable: Int
    public let missing: Int

    public init(
        id: UUID = UUID(),
        addedCount: Int,
        startedImmediately: Bool,
        alreadyQueued: Int = 0,
        unreadable: Int = 0,
        missing: Int = 0
    ) {
        self.id = id
        self.addedCount = addedCount
        self.startedImmediately = startedImmediately
        self.alreadyQueued = alreadyQueued
        self.unreadable = unreadable
        self.missing = missing
    }

    public var toastTitle: String {
        if addedCount > 0 {
            if startedImmediately {
                return addedCount == 1 ? "Converting 1 item…" : "Converting \(addedCount) items…"
            }
            return addedCount == 1 ? "Added 1 item to Queue" : "Added \(addedCount) items to Queue"
        }
        if alreadyQueued > 0 {
            return alreadyQueued == 1 ? "Already in Queue" : "\(alreadyQueued) items already in Queue"
        }
        return "Nothing was added to Queue"
    }

    public var showsViewQueueAction: Bool {
        addedCount > 0 || alreadyQueued > 0
    }
}

/// What the Convert tool needs from the platform it runs on, given by the shell. Each has a do-nothing default, so the
/// model works (and is tested) without a window. Nothing here names AppKit or UIKit.
@MainActor
public struct ConvertHost {
    /// Brings the main window to the front, showing it first when it was closed or minimized.
    public var showMainWindow: () -> Void = {}
    /// The window's undo manager, which Edit → Undo and Redo use.
    public var undoManager: () -> UndoManager? = { nil }
    /// Opens files in their default app.
    public var open: ([URL]) -> Void = { _ in }
    /// Shows files in the file manager, selected.
    public var reveal: ([URL]) -> Void = { _ in }
    /// Shows a video in Photos (by its local identifier); nothing in Photos changes.
    public var showInPhotos: (String) -> Void = { _ in }
    /// Opens the system's privacy settings, so a person can allow Photos access.
    public var openPhotosAccessSettings: () -> Void = {}
    public var beep: () -> Void = {}
    /// Asks, once per launch, to post notifications; called when the first job is added.
    public var requestNotificationAuthorization: () -> Void = {}
    /// Navigates to the Queue screen so the person can watch or manage queued items.
    public var openQueue: () -> Void = {}
    /// Called whenever an enqueue batch completes so the shell can show a toast or status banner.
    public var onEnqueued: (ConvertEnqueueFeedback) -> Void = { _ in }

    public init() {}
}

/// The Convert tool's observable state and logic: the libraries' browsers, the choices that become a job, the loss
/// review, the Photos originals waiting to be deleted, and the pages' selection. The queue, the pressure rules, the
/// settings and the libraries themselves are the shared `AppServices`; this model uses them and owns no part of them.
@MainActor
@Observable
public final class ConvertModel {
    enum Keys {
        static let inspector = "window.inspectorPresented"
        static let selectedPage = "window.selectedPage"
    }

    // MARK: Services

    public let services: AppServices
    @ObservationIgnored public let tool: ConvertTool
    /// What the platform provides: set by the shell once its window exists.
    @ObservationIgnored public var host = ConvertHost()

    // MARK: Navigation
    public var selection: VideoPage? = .localFiles {
        didSet {
            if let key = selection?.persistenceKey { services.defaults.set(key, forKey: Keys.selectedPage) }
            browser.filter = badgeFilter
            // A preview belongs to the page it was opened on.
            quickLookURL = nil
        }
    }
    public var isInspectorPresented: Bool {
        didSet { services.defaults.set(isInspectorPresented, forKey: Keys.inspector) }
    }
    /// iOS library grids set this while multi-select mode is active so the root shell can hide overlapping bars.
    public var isSelecting = false
    public var isImporterPresented = false
    public var quickLookURL: URL?

    // MARK: Conversion choices
    public var preset: Preset {
        didSet { services.defaults.set(preset.rawValue, forKey: AppSettings.Keys.preset) }
    }
    public var compressPreset: CompressPreset {
        didSet { services.defaults.set(compressPreset.rawValue, forKey: AppSettings.Keys.compressPreset) }
    }
    public var isCompressPresented = false
    /// Presets chosen in the inspector for single videos; the header's `preset` is everyone else's (spec 8.2).
    /// Kept for the session.
    public var presetOverrides = PresetOverrides<UUID>()
    public var advanced: AdvancedOptions
    public var videoActionOptions = VideoActionOptions()
    public var imageAdvanced: ImageAdvancedOptions
    public var saveLocation: SaveLocation
    /// Where the Videos page puts converted copies.
    public var photosSaveLocation = PhotosSaveLocation()

    // MARK: Replace, loss review and messages
    public var isConfirmingCancelAll = false
    public var isConfirmingReplace = false
    /// Which job kind triggered the Replace confirmation, so confirming starts the same operation.
    @ObservationIgnored var pendingReplaceKind: ConvertJobKind = .shrink
    /// Whether the add in progress (it may wait on the Replace confirmation or the loss sheet) starts the queue:
    /// Convert Now says yes, Add to Queue says no, and nil follows the Auto-start setting. Set by every request,
    /// consumed when the jobs are added.
    @ObservationIgnored var addStartsQueue: Bool?
    /// The first Replace in a session asks for confirmation; later ones don't, once videos were added with it.
    @ObservationIgnored public var replaceConsent = ReplaceConsent()
    /// Videos that would lose metadata, waiting for the user's decision before they are added (spec 8.4).
    public var lossReview: LossReview?
    /// A message for the user: something couldn't be added, was already queued, or the saved queue was unreadable.
    public var alert: AppAlert?
    /// True while checking file availability and metadata loss before queueing or presenting `lossReview`.
    public private(set) var isPreparingToQueue = false
    /// Outcome of the most recent enqueue attempt, for shell toasts and inline status banners.
    public private(set) var lastEnqueueFeedback: ConvertEnqueueFeedback?
    /// Live or most recent queue status per library item key, rebuilt in `jobsChanged(_:)` for O(1) lookups.
    private(set) var jobStatusByKey: [String: LibraryItemJobStatus] = [:]
    @ObservationIgnored private var preparingQueueDepth = 0

    // MARK: Libraries
    public let library: LocalLibrary
    /// Grouping, sort, search, filter and selection for the grid, with cached sections and savings.
    public let browser: LibraryBrowser
    /// The user's Photos videos, loaded when the Videos page first opens (never at launch).
    public let photos: PhotosLibrary
    /// The Videos page's own grouping, sort, search, filters and selection.
    public let photosBrowser: LibraryBrowser
    public let thumbnailSource: ThumbnailSource
    /// On-device Apple Intelligence features; every control hides while the model is unavailable.
    public let assistant: AssistantServices

    // MARK: Photos originals
    /// The originals in `services.pendingDeletions`, mirrored for the pending-deletion bar.
    public var pendingOriginals: [PendingDeletion] = []
    /// How the last attempt to move them to Recently Deleted went, until the next one.
    public var originalsNotice: OriginalsNotice?
    /// True from the delete call until Photos has answered (it waits for the user's confirmation).
    public var isMovingOriginals = false
    /// Originals pending when the user declined the confirmation; a run that adds none doesn't ask again.
    @ObservationIgnored var declinedOriginals: Set<String> = []
    /// Whether the app is currently in the foreground. Originals deletion is foreground-only because Photos requires
    /// a foreground system confirmation; iOS scenes update this from `scenePhase`.
    public var isForeground = true {
        didSet {
            if isForeground {
                let latest = services.pendingDeletions.all
                if pendingOriginals != latest { pendingOriginals = latest }
            }
        }
    }
    /// Completed Replace jobs already reflected in the library; nil until the first queue update, which seeds it
    /// with the jobs finished in earlier sessions.
    @ObservationIgnored var reconciledReplaceIDs: Set<UUID>?

    public init(services: AppServices) {
        self.services = services
        let defaults = services.defaults
        self.preset = defaults.string(forKey: AppSettings.Keys.preset).flatMap(Preset.init(rawValue:)) ?? .balanced
        self.compressPreset =
            defaults.string(forKey: AppSettings.Keys.compressPreset).flatMap(CompressPreset.init(rawValue:))
            ?? .balanced
        self.isInspectorPresented = defaults.object(forKey: Keys.inspector) as? Bool ?? true
        // Back on the page the last session ended on; Ask only if the assistant can be asked again.
        if let page = defaults.string(forKey: Keys.selectedPage).flatMap(VideoPage.init(persistenceKey:)),
            page != .ask || services.assistantAvailability.isAvailable
        {
            self.selection = page
        }
        self.saveLocation = AppSettings.defaultSaveLocation(defaults)
        self.advanced = AppSettings.defaultAdvancedOptions(defaults)
        self.imageAdvanced = AppSettings.defaultImageOptions(defaults)
        let library = services.library.local
        self.library = library
        self.browser = LibraryBrowser(collection: library)
        let photos = services.library.photos
        self.photos = photos
        self.photosBrowser = LibraryBrowser(collection: photos)
        self.thumbnailSource = services.library.thumbnailSource
        self.assistant = AssistantServices(client: services.assistantClient)
        self.pendingOriginals = services.pendingDeletions.all
        // The runner asks for the backup folder at each Replace, so the setting applies without rebuilding the queue.
        self.tool = ConvertTool(
            photoStore: services.library.photoStore, pendingDeletions: services.pendingDeletions,
            originalsBackup: AppSettings.originalsBackupProvider(defaults))
        services.register(tool)
        wirePhotosBrowsing()
        services.registerAssistantTools(ConvertAssistantToolProvider(model: self))
        refreshJobStatusIndex(services.jobs)
        services.observeJobs { [weak self] jobs in self?.jobsChanged(jobs) }
        services.observeRunFinished { [weak self] _ in self?.moveOriginalsAfterRun() }
    }

    // MARK: Shared services, as the pages read them

    public var queue: JobQueue { services.queue }
    public var defaults: UserDefaults { services.defaults }
    public var pendingDeletions: PendingDeletions { services.pendingDeletions }
    public var photoStore: any PhotoStore { services.library.photoStore }
    public var jobs: [Job] { services.jobs }
    /// Counts, saved total and running progress for the Activity rows.
    public var activity: ActivitySummary { services.activity }
    public var isQueuePaused: Bool {
        get { services.isQueuePaused }
        set { services.isQueuePaused = newValue }
    }
    public var queuePause: QueuePause { services.queuePause }

    /// Starts the shared services (the queue, the pressure rules) and says so when the saved queue was unreadable.
    /// Safe to call more than once.
    public func start() async {
        await services.start()
        if let message = services.queueLoadError, alert == nil {
            alert = AppAlert(title: "Couldn't Read the Queue", message: message)
        }
    }

    /// Stops scanning (items found so far stay), lets library saves finish, and stops the queue before the app
    /// quits. The running job goes back to the queue and starts over next launch.
    public func prepareForTermination() async {
        library.cancelScan()
        await library.waitUntilIdle()
        await services.prepareForTermination()
    }

    /// Overview's "Allow access to Photos…": asks for access (the system prompt), then opens Videos, which shows
    /// the videos, or why there are none when access was refused.
    public func allowPhotos() {
        Task {
            await photos.requestAccess()
            selection = .photosVideos
        }
    }

    /// Adds files or folders dropped or picked by the user. Only reads them.
    public func addFiles(_ urls: [URL]) {
        library.add(urls)
        selection = .localFiles
    }

    /// Puts the Settings window's Save To default into the inspector.
    public func applyDefaultSaveLocation() {
        saveLocation = AppSettings.defaultSaveLocation(defaults)
    }

    /// Puts the stored default conversion options (resolution, bit rate, frame rate, format) into the inspector.
    public func applyDefaultAdvancedOptions() {
        advanced = AppSettings.defaultAdvancedOptions(defaults)
        imageAdvanced = AppSettings.defaultImageOptions(defaults)
    }

    /// Finds a loaded Photos or Local Files item by its library `id`.
    public func item(withID id: UUID) -> LibraryItem? {
        photos.items.first { $0.id == id } ?? library.items.first { $0.id == id }
    }

    func beginPreparingToQueue() {
        preparingQueueDepth += 1
        if !isPreparingToQueue { isPreparingToQueue = true }
    }

    func endPreparingToQueue() {
        preparingQueueDepth = max(0, preparingQueueDepth - 1)
        if preparingQueueDepth == 0, isPreparingToQueue { isPreparingToQueue = false }
    }

    func recordEnqueueFeedback(_ feedback: ConvertEnqueueFeedback) {
        lastEnqueueFeedback = feedback
    }

    func setJobStatusIndex(_ index: [String: LibraryItemJobStatus]) {
        jobStatusByKey = index
    }
}

/// A titled message shown in an alert.
public struct AppAlert: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let title: String
    public let message: String

    public init(title: String, message: String) {
        self.title = title
        self.message = message
    }
}
