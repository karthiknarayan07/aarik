import AppCore
#if os(macOS)
    import Darwin
#endif
import Foundation
import Observation
import UniformTypeIdentifiers

/// What an Autopilot watched folder does when a settled file arrives.
public enum WatchedFolderAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case shrinkMedia
    case compressVideosOnly
    case compressImagesOnly
    case scrubMetadata

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .shrinkMedia: "Shrink Videos & Images"
        case .compressVideosOnly: "Shrink Videos Only"
        case .compressImagesOnly: "Optimize Images Only"
        case .scrubMetadata: "Strip Private Metadata"
        }
    }

    public var detail: String {
        switch self {
        case .shrinkMedia: "Queues new videos and photos automatically through the safe conversion queue."
        case .compressVideosOnly: "Queues new screen recordings and videos; leaves images alone."
        case .compressImagesOnly: "Optimizes new PNG/JPEG/HEIC images automatically."
        case .scrubMetadata: "Creates GPS-free verified copies in Metadata Lab."
        }
    }

    public func matches(category: DropItemCategory) -> Bool {
        switch self {
        case .shrinkMedia: category == .video || category == .image
        case .compressVideosOnly: category == .video
        case .compressImagesOnly: category == .image
        case .scrubMetadata: category == .image || category == .video || category == .pdf || category == .audio
        }
    }
}

/// One user-configured watched folder rule.
public struct WatchedFolderRule: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var displayName: String
    public var folderBookmark: Data?
    public var fallbackPath: String?
    public var action: WatchedFolderAction
    public var isEnabled: Bool
    public var minimumAgeSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        displayName: String,
        folderBookmark: Data? = nil,
        fallbackPath: String? = nil,
        action: WatchedFolderAction = .shrinkMedia,
        isEnabled: Bool = true,
        minimumAgeSeconds: TimeInterval = 2.5
    ) {
        self.id = id
        self.displayName = displayName
        self.folderBookmark = folderBookmark
        self.fallbackPath = fallbackPath
        self.action = action
        self.isEnabled = isEnabled
        self.minimumAgeSeconds = minimumAgeSeconds
    }
}

/// Pure, testable file scanner for watched folders.
public enum WatchedFolderScanner {
    private static let ignoredOutputSuffixes = [
        " (Shrunk)",
        " (Cleaned)",
        " (Compressed)",
        " (Trimmed)",
        " (Muted)",
        " (Audio)",
        " (Animation)",
        " (1080p)",
    ]

    public static func scan(
        directory: URL,
        rule: WatchedFolderRule,
        processedPaths: Set<String>,
        now: Date = Date()
    ) -> [URL] {
        guard rule.isEnabled else { return [] }
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isPackageKey, .isHiddenKey,
            .contentModificationDateKey, .contentTypeKey,
        ]
        guard
            let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            )
        else { return [] }

        var matched: [URL] = []
        for url in items {
            let name = url.lastPathComponent
            if name.hasPrefix(".") || name.contains(".partial") { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            if ignoredOutputSuffixes.contains(where: { stem.hasSuffix($0) }) { continue }

            let canonical = url.standardizedFileURL.resolvingSymlinksInPath().path
            if processedPaths.contains(canonical) { continue }

            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                values.isRegularFile == true,
                values.isDirectory != true,
                values.isPackage != true,
                values.isHidden != true
            else { continue }

            if let modified = values.contentModificationDate,
                now.timeIntervalSince(modified) < rule.minimumAgeSeconds
            {
                continue
            }

            let category = UniversalDropClassifier.category(
                contentType: values.contentType ?? UTType(filenameExtension: url.pathExtension),
                isDirectory: false,
                isPackage: false
            )
            guard rule.action.matches(category: category) else { continue }
            matched.append(url)
        }
        return matched.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

/// Persists watched-folder Autopilot rules and monitors enabled folders on macOS.
@MainActor
@Observable
public final class FolderWatcher {
    private enum Keys {
        static let rules = "autopilot.watchedFolderRules"
        static let processed = "autopilot.processedFilePaths"
    }

    public private(set) var rules: [WatchedFolderRule] = []
    public private(set) var lastTriggeredSummary: String?
    public private(set) var processedCount = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var processedPaths: Set<String> = []
    @ObservationIgnored private var onDiscover: (@MainActor ([URL], WatchedFolderRule) -> Void)?

    #if os(macOS)
        @ObservationIgnored private var sources: [UUID: DispatchSourceFileSystemObject] = [:]
        @ObservationIgnored private var descriptors: [UUID: Int32] = [:]
        @ObservationIgnored private var activeScopedFolders: [UUID: URL] = [:]
        @ObservationIgnored private var pollTask: Task<Void, Never>?
    #endif

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadState()
    }

    public func start(onDiscover: @escaping @MainActor ([URL], WatchedFolderRule) -> Void) {
        self.onDiscover = onDiscover
        #if os(macOS)
            rebuildMonitors()
        #endif
    }

    public func stop() {
        #if os(macOS)
            pollTask?.cancel()
            pollTask = nil
            tearDownMonitors()
        #endif
    }

    public func addFolder(url: URL, action: WatchedFolderAction = .shrinkMedia) throws {
        #if os(macOS)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
            let bookmark: Data? = nil
        #endif
        let rule = WatchedFolderRule(
            displayName: url.lastPathComponent,
            folderBookmark: bookmark,
            fallbackPath: url.path,
            action: action,
            isEnabled: true
        )
        rules.append(rule)
        seedExistingFilesAsSeen(for: rule, directory: url)
        saveRules()
        #if os(macOS)
            rebuildMonitors()
        #endif
    }

    public func toggleRule(id: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].isEnabled.toggle()
        saveRules()
        #if os(macOS)
            rebuildMonitors()
        #endif
    }

    public func updateAction(id: UUID, action: WatchedFolderAction) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].action = action
        saveRules()
    }

    public func removeRule(id: UUID) {
        rules.removeAll { $0.id == id }
        saveRules()
        #if os(macOS)
            rebuildMonitors()
        #endif
    }

    private func seedExistingFilesAsSeen(for rule: WatchedFolderRule, directory: URL) {
        // Seed pre-existing files so turning on Autopilot only acts on newly added files.
        let existing = WatchedFolderScanner.scan(
            directory: directory, rule: rule, processedPaths: [], now: .distantFuture)
        for file in existing {
            processedPaths.insert(file.standardizedFileURL.resolvingSymlinksInPath().path)
        }
        saveProcessed()
    }

    private func loadState() {
        if let data = defaults.data(forKey: Keys.rules),
            let decoded = try? JSONDecoder().decode([WatchedFolderRule].self, from: data)
        {
            rules = decoded
        }
        if let saved = defaults.stringArray(forKey: Keys.processed) {
            processedPaths = Set(saved)
        }
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: Keys.rules)
        }
    }

    private func saveProcessed() {
        // Keep bounded history to prevent unbounded UserDefaults growth.
        let capped = Array(processedPaths.suffix(2000))
        defaults.set(capped, forKey: Keys.processed)
    }

    #if os(macOS)
        private func resolveDirectory(for rule: WatchedFolderRule) -> URL? {
            if let bookmark = rule.folderBookmark {
                var stale = false
                if let resolved = try? URL(
                    resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil,
                    bookmarkDataIsStale: &stale)
                {
                    if resolved.startAccessingSecurityScopedResource() {
                        activeScopedFolders[rule.id] = resolved
                    }
                    return resolved
                }
            }
            if let path = rule.fallbackPath {
                return URL(filePath: path, directoryHint: .isDirectory)
            }
            return nil
        }

        private func tearDownMonitors() {
            for (_, source) in sources {
                source.cancel()
            }
            sources.removeAll()
            descriptors.removeAll()
            for (_, url) in activeScopedFolders {
                url.stopAccessingSecurityScopedResource()
            }
            activeScopedFolders.removeAll()
        }

        private func rebuildMonitors() {
            tearDownMonitors()
            pollTask?.cancel()
            pollTask = nil

            let enabledRules = rules.filter(\.isEnabled)
            guard !enabledRules.isEmpty else { return }

            for rule in enabledRules {
                guard let dir = resolveDirectory(for: rule) else { continue }
                let fd = open(dir.path, O_EVTONLY)
                guard fd >= 0 else { continue }
                descriptors[rule.id] = fd
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd, eventMask: [.write, .extend, .rename], queue: .main)
                source.setEventHandler { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.scanAllEnabled()
                    }
                }
                source.setCancelHandler {
                    close(fd)
                }
                sources[rule.id] = source
                source.resume()
            }

            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { break }
                    self?.scanAllEnabled()
                }
            }
        }

        public func scanAllEnabled() {
            for rule in rules where rule.isEnabled {
                let dir = activeScopedFolders[rule.id] ?? rule.fallbackPath.map { URL(filePath: $0) }
                guard let dir else { continue }
                let found = WatchedFolderScanner.scan(
                    directory: dir, rule: rule, processedPaths: processedPaths)
                guard !found.isEmpty else { continue }
                for url in found {
                    processedPaths.insert(url.standardizedFileURL.resolvingSymlinksInPath().path)
                }
                processedCount += found.count
                lastTriggeredSummary = "\(found.count) \(found.count == 1 ? "file" : "files") in \(rule.displayName)"
                saveProcessed()
                onDiscover?(found, rule)
            }
        }
    #endif
}
