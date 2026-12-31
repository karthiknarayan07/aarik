import Foundation
import MediaEngine
import UniformTypeIdentifiers

/// Strategy used by `SmartFolderOrganizer` to group files into destination subfolders.
public enum FolderOrganizeStrategy: String, CaseIterable, Identifiable, Sendable {
    case byFileType
    case byYearMonth
    case bySizeTier

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .byFileType: "By Type"
        case .byYearMonth: "By Year / Month"
        case .bySizeTier: "By Size"
        }
    }

    public var summary: String {
        switch self {
        case .byFileType:
            "Groups files into Videos, Images, PDFs & Documents, Archives, Audio, Code & Text, and Other."
        case .byYearMonth:
            "Groups files into Year/Year-Month folders using each file's creation or modification date."
        case .bySizeTier:
            "Groups files into Large (100 MB+), Medium (10–100 MB), and Small (< 10 MB)."
        }
    }

    public var systemImage: String {
        switch self {
        case .byFileType: "doc.on.doc"
        case .byYearMonth: "calendar"
        case .bySizeTier: "internaldrive"
        }
    }
}

/// One planned non-overwriting file move inside a `FolderOrganizePlan`.
public struct FolderOrganizeMoveItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let destinationURL: URL
    public let groupName: String
    public let fileName: String
    public let destinationFileName: String
    public let byteSize: Int64
    public let hadCollisionResolved: Bool
    public var isSelected: Bool

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        destinationURL: URL,
        groupName: String,
        fileName: String,
        destinationFileName: String,
        byteSize: Int64,
        hadCollisionResolved: Bool,
        isSelected: Bool = true
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.groupName = groupName
        self.fileName = fileName
        self.destinationFileName = destinationFileName
        self.byteSize = byteSize
        self.hadCollisionResolved = hadCollisionResolved
        self.isSelected = isSelected
    }
}

/// Complete dry-run plan describing every file move and target subfolder summary before touching disk.
public struct FolderOrganizePlan: Equatable, Sendable {
    public let rootURL: URL
    public let strategy: FolderOrganizeStrategy
    public let items: [FolderOrganizeMoveItem]
    public let skippedHiddenOrSymlinkCount: Int

    public init(
        rootURL: URL,
        strategy: FolderOrganizeStrategy,
        items: [FolderOrganizeMoveItem],
        skippedHiddenOrSymlinkCount: Int
    ) {
        self.rootURL = rootURL
        self.strategy = strategy
        self.items = items
        self.skippedHiddenOrSymlinkCount = skippedHiddenOrSymlinkCount
    }

    public var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.byteSize }
    }

    public var collisionCount: Int {
        items.filter(\.hadCollisionResolved).count
    }

    public var groupSummaries: [(groupName: String, count: Int, totalBytes: Int64)] {
        var counts: [String: Int] = [:]
        var bytes: [String: Int64] = [:]
        for item in items {
            counts[item.groupName, default: 0] += 1
            bytes[item.groupName, default: 0] += item.byteSize
        }

        let orderedNames = SmartFolderOrganizer.orderedGroupNames(
            Array(counts.keys),
            strategy: strategy)
        return orderedNames.compactMap { name in
            guard let count = counts[name] else { return nil }
            return (groupName: name, count: count, totalBytes: bytes[name] ?? 0)
        }
    }
}

/// Reversible record of executed moves and newly created directories (deepest-first) for full Undo.
public struct FolderOrganizeReceipt: Equatable, Sendable {
    /// One executed source-to-destination move pair.
    public struct MovedPair: Equatable, Hashable, Sendable {
        public let source: URL
        public let destination: URL

        public init(source: URL, destination: URL) {
            self.source = source
            self.destination = destination
        }
    }

    public let movedPairs: [MovedPair]
    public let createdDirectories: [URL]

    public init(movedPairs: [MovedPair], createdDirectories: [URL]) {
        self.movedPairs = movedPairs
        self.createdDirectories = createdDirectories
    }
}

/// Outcome returned after undoing a `FolderOrganizeReceipt`.
public struct FolderOrganizeUndoResult: Equatable, Sendable {
    public let restoredCount: Int
    public let removedEmptyDirectoryCount: Int

    public init(restoredCount: Int, removedEmptyDirectoryCount: Int) {
        self.restoredCount = restoredCount
        self.removedEmptyDirectoryCount = removedEmptyDirectoryCount
    }
}

/// Errors thrown by `SmartFolderOrganizer`.
public enum SmartFolderOrganizerError: LocalizedError, Equatable, Sendable {
    case notADirectory(String)
    case destinationOccupied(String)
    case nothingSelected

    public var errorDescription: String? {
        switch self {
        case .notADirectory(let name):
            "\(name) is not a readable folder."
        case .destinationOccupied(let name):
            "Could not move file because \(name) already exists at the destination."
        case .nothingSelected:
            "Select at least one file to organize."
        }
    }
}

/// Offline rule-based folder organizer supporting dry-run previews, non-overwriting moves, rollback, and full Undo.
public enum SmartFolderOrganizer: Sendable {
    private static let largeTierMinimumBytes: Int64 = 100_000_000
    private static let mediumTierMinimumBytes: Int64 = 10_000_000

    private static let canonicalFileTypeGroups = [
        "Videos",
        "Images",
        "PDFs & Documents",
        "Archives",
        "Audio",
        "Code & Text",
        "Other",
    ]

    private static let canonicalSizeTierGroups = [
        "Large (100 MB+)",
        "Medium (10–100 MB)",
        "Small (< 10 MB)",
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts",
        "wmv", "flv", "3gp", "mpg", "mpeg", "prores", "ogv",
    ]

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tiff",
        "tif", "bmp", "raw", "dng", "cr2", "cr3", "nef", "arw",
        "orf", "raf", "svg", "psd", "ico", "avif", "jxl",
    ]

    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "pages", "rtf", "rtfd", "xls", "xlsx",
        "numbers", "ppt", "pptx", "key", "epub", "odt", "ods", "odp",
        "csv", "tsv",
    ]

    private static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar",
        "dmg", "pkg", "iso", "xip", "cab", "deb", "rpm", "msi",
        "apk", "ipa", "zst",
    ]

    private static let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "ogg",
        "opus", "wma", "alac", "caf", "mid", "midi",
    ]

    private static let codeAndTextExtensions: Set<String> = [
        "swift", "py", "js", "ts", "tsx", "jsx", "c", "h", "cpp",
        "hpp", "cc", "m", "mm", "go", "rs", "java", "kt", "rb",
        "php", "sh", "bash", "zsh", "fish", "json", "yaml", "yml",
        "toml", "xml", "html", "htm", "css", "scss", "sql", "txt",
        "md", "markdown", "log", "ini", "cfg", "conf", "env",
        "xcconfig", "plist", "strings", "gradle",
    ]

    /// Builds a dry-run `FolderOrganizePlan` off `@MainActor` without modifying anything on disk.
    public static func plan(
        folder: URL,
        strategy: FolderOrganizeStrategy,
        includeSubfolders: Bool = false
    ) async throws -> FolderOrganizePlan {
        try await runDetached {
            try planSync(folder: folder, strategy: strategy, includeSubfolders: includeSubfolders)
        }
    }

    /// Executes the selected moves from `plan` without ever overwriting an existing file.
    /// Rolls back all prior moves in reverse order and removes newly created empty folders on any mid-batch error.
    public static func execute(
        plan: FolderOrganizePlan,
        selectedIDs: Set<UUID>
    ) async throws -> FolderOrganizeReceipt {
        let selectedItems = plan.items.filter { selectedIDs.contains($0.id) }
        guard !selectedItems.isEmpty else {
            throw SmartFolderOrganizerError.nothingSelected
        }
        return try await runDetached {
            try executeSync(rootURL: plan.rootURL, items: selectedItems)
        }
    }

    /// Restores every moved file in reverse order without overwriting, then removes newly created empty folders.
    public static func undo(
        receipt: FolderOrganizeReceipt
    ) async throws -> FolderOrganizeUndoResult {
        try await runDetached {
            try undoSync(receipt: receipt)
        }
    }

    // MARK: - Classification Helpers

    static func fileTypeGroupName(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return "Other" }

        if videoExtensions.contains(ext) { return "Videos" }
        if imageExtensions.contains(ext) { return "Images" }
        if documentExtensions.contains(ext) { return "PDFs & Documents" }
        if archiveExtensions.contains(ext) { return "Archives" }
        if audioExtensions.contains(ext) { return "Audio" }
        if codeAndTextExtensions.contains(ext) { return "Code & Text" }

        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .movie) || type.conforms(to: .video) {
                return "Videos"
            }
            if type.conforms(to: .image) {
                return "Images"
            }
            if type.conforms(to: .pdf) || type.conforms(to: .presentation)
                || type.conforms(to: .spreadsheet) || type.conforms(to: .rtf)
            {
                return "PDFs & Documents"
            }
            if type.conforms(to: .archive) || type.conforms(to: .diskImage) {
                return "Archives"
            }
            if type.conforms(to: .audio) {
                return "Audio"
            }
            if type.conforms(to: .sourceCode) || type.conforms(to: .plainText)
                || type.conforms(to: .json) || type.conforms(to: .xml)
                || type.conforms(to: .html)
            {
                return "Code & Text"
            }
        }
        return "Other"
    }

    static func sizeTierGroupName(for byteSize: Int64) -> String {
        if byteSize >= largeTierMinimumBytes {
            return "Large (100 MB+)"
        }
        if byteSize >= mediumTierMinimumBytes {
            return "Medium (10–100 MB)"
        }
        return "Small (< 10 MB)"
    }

    static func orderedGroupNames(_ names: [String], strategy: FolderOrganizeStrategy) -> [String] {
        switch strategy {
        case .byFileType:
            let rank = Dictionary(uniqueKeysWithValues: canonicalFileTypeGroups.enumerated().map { ($1, $0) })
            return names.sorted { lhs, rhs in
                let leftRank = rank[lhs] ?? Int.max
                let rightRank = rank[rhs] ?? Int.max
                if leftRank != rightRank { return leftRank < rightRank }
                return lhs < rhs
            }
        case .bySizeTier:
            let rank = Dictionary(uniqueKeysWithValues: canonicalSizeTierGroups.enumerated().map { ($1, $0) })
            return names.sorted { lhs, rhs in
                let leftRank = rank[lhs] ?? Int.max
                let rightRank = rank[rhs] ?? Int.max
                if leftRank != rightRank { return leftRank < rightRank }
                return lhs < rhs
            }
        case .byYearMonth:
            return names.sorted { $0 > $1 }
        }
    }

    // MARK: - Private Synchronous Implementations

    private struct CandidateFile {
        let sourceURL: URL
        let relativeComponents: [String]
        let fileName: String
        let byteSize: Int64
        let effectiveDate: Date
    }

    private static func planSync(
        folder: URL,
        strategy: FolderOrganizeStrategy,
        includeSubfolders: Bool
    ) throws -> FolderOrganizePlan {
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let standardizedRoot = folder.standardizedFileURL
        let resolvedRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw SmartFolderOrganizerError.notADirectory(folder.lastPathComponent)
        }

        let resourceKeys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .isHiddenKey,
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey,
        ]
        let keyList = Array(resourceKeys)
        let rootComponents = resolvedRoot.pathComponents

        var candidates: [CandidateFile] = []
        var skippedHiddenOrSymlinkCount = 0

        if includeSubfolders {
            guard
                let enumerator = fm.enumerator(
                    at: resolvedRoot,
                    includingPropertiesForKeys: keyList,
                    options: [.skipsPackageDescendants])
            else {
                return FolderOrganizePlan(
                    rootURL: standardizedRoot,
                    strategy: strategy,
                    items: [],
                    skippedHiddenOrSymlinkCount: 0)
            }

            for case let itemURL as URL in enumerator {
                try Task.checkCancellation()
                let name = itemURL.lastPathComponent
                let vals = try? itemURL.resourceValues(forKeys: resourceKeys)

                if name.hasPrefix(".") || vals?.isHidden == true {
                    skippedHiddenOrSymlinkCount += 1
                    if vals?.isDirectory == true || vals?.isSymbolicLink == true {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                if vals?.isSymbolicLink == true {
                    skippedHiddenOrSymlinkCount += 1
                    enumerator.skipDescendants()
                    continue
                }

                if vals?.isPackage == true {
                    enumerator.skipDescendants()
                    continue
                }

                if vals?.isDirectory == true {
                    continue
                }

                guard vals?.isRegularFile == true else { continue }

                if let candidate = makeCandidate(
                    itemURL: itemURL,
                    vals: vals,
                    rootComponents: rootComponents,
                    standardizedRoot: standardizedRoot)
                {
                    candidates.append(candidate)
                }
            }
        } else {
            let children = try fm.contentsOfDirectory(
                at: resolvedRoot,
                includingPropertiesForKeys: keyList,
                options: [])

            for itemURL in children {
                try Task.checkCancellation()
                let name = itemURL.lastPathComponent
                let vals = try? itemURL.resourceValues(forKeys: resourceKeys)

                if name.hasPrefix(".") || vals?.isHidden == true {
                    skippedHiddenOrSymlinkCount += 1
                    continue
                }

                if vals?.isSymbolicLink == true {
                    skippedHiddenOrSymlinkCount += 1
                    continue
                }

                if vals?.isPackage == true || vals?.isDirectory == true {
                    continue
                }

                guard vals?.isRegularFile == true else { continue }

                if let candidate = makeCandidate(
                    itemURL: itemURL,
                    vals: vals,
                    rootComponents: rootComponents,
                    standardizedRoot: standardizedRoot)
                {
                    candidates.append(candidate)
                }
            }
        }

        candidates.sort { lhs, rhs in
            let leftPath = lhs.relativeComponents.joined(separator: "/")
            let rightPath = rhs.relativeComponents.joined(separator: "/")
            let folded = leftPath.localizedStandardCompare(rightPath)
            if folded != .orderedSame {
                return folded == .orderedAscending
            }
            return leftPath < rightPath
        }

        let calendar = Calendar.current
        var plannedDestinations = Set<String>()
        var plannedItems: [FolderOrganizeMoveItem] = []
        plannedItems.reserveCapacity(candidates.count)

        for candidate in candidates {
            try Task.checkCancellation()

            let (groupName, targetDirComponents) = targetGroup(
                for: candidate,
                strategy: strategy,
                calendar: calendar)

            let sourceParentComponents = Array(candidate.relativeComponents.dropLast())
            if sourceParentComponents == targetDirComponents {
                // File is already inside its target destination folder.
                continue
            }

            let targetDirectory = buildDirectoryURL(base: standardizedRoot, components: targetDirComponents)
            let resolved = resolveCollisionFreeDestination(
                fileName: candidate.fileName,
                in: targetDirectory,
                plannedDestinations: &plannedDestinations,
                fm: fm)

            plannedItems.append(
                FolderOrganizeMoveItem(
                    sourceURL: candidate.sourceURL,
                    destinationURL: resolved.url,
                    groupName: groupName,
                    fileName: candidate.fileName,
                    destinationFileName: resolved.fileName,
                    byteSize: candidate.byteSize,
                    hadCollisionResolved: resolved.hadCollision,
                    isSelected: true))
        }

        return FolderOrganizePlan(
            rootURL: standardizedRoot,
            strategy: strategy,
            items: plannedItems,
            skippedHiddenOrSymlinkCount: skippedHiddenOrSymlinkCount)
    }

    private static func executeSync(
        rootURL: URL,
        items: [FolderOrganizeMoveItem]
    ) throws -> FolderOrganizeReceipt {
        let accessed = rootURL.startAccessingSecurityScopedResource()
        defer { if accessed { rootURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let standardizedRoot = rootURL.standardizedFileURL
        let resolvedRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw SmartFolderOrganizerError.notADirectory(rootURL.lastPathComponent)
        }

        var movedPairs: [FolderOrganizeReceipt.MovedPair] = []
        movedPairs.reserveCapacity(items.count)
        var createdDirectories: [URL] = []
        var createdDirPaths = Set<String>()

        for item in items {
            do {
                try Task.checkCancellation()

                let source = item.sourceURL.standardizedFileURL
                let destination = item.destinationURL.standardizedFileURL
                let parentDir = destination.deletingLastPathComponent().standardizedFileURL

                let newlyCreated = try createMissingDirectories(
                    upTo: parentDir,
                    root: standardizedRoot,
                    fm: fm)
                for dir in newlyCreated {
                    let path = dir.standardizedFileURL.path
                    if createdDirPaths.insert(path).inserted {
                        createdDirectories.append(dir.standardizedFileURL)
                    }
                }

                // Never overwrite an existing file or symlink at destination.
                guard !itemExists(at: destination, fm: fm) else {
                    throw SmartFolderOrganizerError.destinationOccupied(destination.lastPathComponent)
                }

                try moveWithoutOverwriting(from: source, to: destination, fm: fm)
                movedPairs.append(
                    FolderOrganizeReceipt.MovedPair(source: source, destination: destination))
            } catch {
                rollback(movedPairs: movedPairs, createdDirectories: createdDirectories, fm: fm)
                throw error
            }
        }

        return FolderOrganizeReceipt(
            movedPairs: movedPairs,
            createdDirectories: sortDeepestFirst(createdDirectories))
    }

    private static func undoSync(receipt: FolderOrganizeReceipt) throws -> FolderOrganizeUndoResult {
        let fm = FileManager.default
        var restoredCount = 0

        for pair in receipt.movedPairs.reversed() {
            try Task.checkCancellation()

            let currentLocation = pair.destination.standardizedFileURL
            let originalLocation = pair.source.standardizedFileURL

            guard !itemExists(at: originalLocation, fm: fm) else {
                throw SmartFolderOrganizerError.destinationOccupied(originalLocation.lastPathComponent)
            }

            let originalParent = originalLocation.deletingLastPathComponent()
            if !fm.fileExists(atPath: originalParent.path) {
                try fm.createDirectory(at: originalParent, withIntermediateDirectories: true)
            }

            try moveWithoutOverwriting(from: currentLocation, to: originalLocation, fm: fm)
            restoredCount += 1
        }

        var removedEmptyDirectoryCount = 0
        var seenPaths = Set<String>()

        for dir in sortDeepestFirst(receipt.createdDirectories) {
            try Task.checkCancellation()
            let standardizedDir = dir.standardizedFileURL
            guard seenPaths.insert(standardizedDir.path).inserted else { continue }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardizedDir.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            let contents = try fm.contentsOfDirectory(atPath: standardizedDir.path)
            if contents.isEmpty {
                try fm.removeItem(at: standardizedDir)
                removedEmptyDirectoryCount += 1
            }
        }

        return FolderOrganizeUndoResult(
            restoredCount: restoredCount,
            removedEmptyDirectoryCount: removedEmptyDirectoryCount)
    }

    // MARK: - Low-Level Helpers

    private static func makeCandidate(
        itemURL: URL,
        vals: URLResourceValues?,
        rootComponents: [String],
        standardizedRoot: URL
    ) -> CandidateFile? {
        let standardizedItem = itemURL.standardizedFileURL
        let itemComponents = standardizedItem.pathComponents
        guard itemComponents.count > rootComponents.count,
            itemComponents.prefix(rootComponents.count).elementsEqual(rootComponents)
        else { return nil }

        let relativeComponents = Array(itemComponents.dropFirst(rootComponents.count))
        guard !relativeComponents.isEmpty else { return nil }
        if relativeComponents.contains(where: { $0.hasPrefix(".") }) {
            return nil
        }

        let sourceURL = buildFileURL(base: standardizedRoot, relativeComponents: relativeComponents)
        let byteSize = Int64(vals?.fileSize ?? 0)
        let effectiveDate = effectiveFileDate(
            creation: vals?.creationDate,
            modification: vals?.contentModificationDate)

        return CandidateFile(
            sourceURL: sourceURL,
            relativeComponents: relativeComponents,
            fileName: sourceURL.lastPathComponent,
            byteSize: byteSize,
            effectiveDate: effectiveDate)
    }

    private static func effectiveFileDate(creation: Date?, modification: Date?) -> Date {
        switch (creation, modification) {
        case (let created?, let modified?):
            min(created, modified)
        case (let created?, nil):
            created
        case (nil, let modified?):
            modified
        case (nil, nil):
            Date()
        }
    }

    private static func targetGroup(
        for candidate: CandidateFile,
        strategy: FolderOrganizeStrategy,
        calendar: Calendar
    ) -> (groupName: String, folderComponents: [String]) {
        switch strategy {
        case .byFileType:
            let name = fileTypeGroupName(for: candidate.sourceURL)
            return (name, [name])
        case .byYearMonth:
            let comps = calendar.dateComponents([.year, .month], from: candidate.effectiveDate)
            let year = comps.year ?? 1970
            let month = comps.month ?? 1
            let yearFolder = String(format: "%04d", year)
            let monthFolder = String(format: "%04d-%02d", year, month)
            return ("\(yearFolder)/\(monthFolder)", [yearFolder, monthFolder])
        case .bySizeTier:
            let name = sizeTierGroupName(for: candidate.byteSize)
            return (name, [name])
        }
    }

    private static func resolveCollisionFreeDestination(
        fileName: String,
        in targetDirectory: URL,
        plannedDestinations: inout Set<String>,
        fm: FileManager
    ) -> (fileName: String, url: URL, hadCollision: Bool) {
        let initialURL = targetDirectory.appending(path: fileName, directoryHint: .notDirectory)
        let initialKey = initialURL.standardizedFileURL.path.lowercased()

        if !itemExists(at: initialURL, fm: fm) && !plannedDestinations.contains(initialKey) {
            plannedDestinations.insert(initialKey)
            return (fileName, initialURL, false)
        }

        let (stem, ext) = splitFileName(fileName)
        var suffix = 2
        while true {
            let candidateName = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
            let candidateURL = targetDirectory.appending(path: candidateName, directoryHint: .notDirectory)
            let candidateKey = candidateURL.standardizedFileURL.path.lowercased()
            if !itemExists(at: candidateURL, fm: fm) && !plannedDestinations.contains(candidateKey) {
                plannedDestinations.insert(candidateKey)
                return (candidateName, candidateURL, true)
            }
            suffix += 1
        }
    }

    private static func splitFileName(_ fileName: String) -> (stem: String, ext: String) {
        let url = URL(filePath: fileName)
        let ext = url.pathExtension
        guard !ext.isEmpty else { return (fileName, "") }
        let stem = url.deletingPathExtension().lastPathComponent
        return (stem, ext)
    }

    private static func itemExists(at url: URL, fm: FileManager) -> Bool {
        if fm.fileExists(atPath: url.path) {
            return true
        }
        return (try? fm.attributesOfItem(atPath: url.path)) != nil
    }

    private static func moveWithoutOverwriting(from source: URL, to destination: URL, fm: FileManager) throws {
        guard !itemExists(at: destination, fm: fm) else {
            throw SmartFolderOrganizerError.destinationOccupied(destination.lastPathComponent)
        }
        do {
            try AtomicOutput.moveWithoutReplacing(source, to: destination)
        } catch let error as POSIXError where error.code == .EEXIST {
            throw SmartFolderOrganizerError.destinationOccupied(destination.lastPathComponent)
        } catch let error as POSIXError where error.code == .EXDEV {
            guard !itemExists(at: destination, fm: fm) else {
                throw SmartFolderOrganizerError.destinationOccupied(destination.lastPathComponent)
            }
            try fm.moveItem(at: source, to: destination)
        }
    }

    private static func createMissingDirectories(
        upTo targetDir: URL,
        root: URL,
        fm: FileManager
    ) throws -> [URL] {
        let standardizedRoot = root.standardizedFileURL
        let standardizedTarget = targetDir.standardizedFileURL
        guard isContained(standardizedTarget, within: standardizedRoot) else {
            throw SmartFolderOrganizerError.notADirectory(targetDir.lastPathComponent)
        }

        var missing: [URL] = []
        var cursor = standardizedTarget
        while cursor.path != standardizedRoot.path {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: cursor.path, isDirectory: &isDir) {
                if !isDir.boolValue {
                    throw SmartFolderOrganizerError.destinationOccupied(cursor.lastPathComponent)
                }
                break
            }
            missing.append(cursor)
            let parent = cursor.deletingLastPathComponent().standardizedFileURL
            if parent.path == cursor.path {
                break
            }
            cursor = parent
        }

        var created: [URL] = []
        created.reserveCapacity(missing.count)
        for dir in missing.reversed() {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            created.append(dir)
        }
        return created
    }

    private static func rollback(
        movedPairs: [FolderOrganizeReceipt.MovedPair],
        createdDirectories: [URL],
        fm: FileManager
    ) {
        for pair in movedPairs.reversed() {
            guard itemExists(at: pair.destination, fm: fm),
                !itemExists(at: pair.source, fm: fm)
            else { continue }
            try? moveWithoutOverwriting(from: pair.destination, to: pair.source, fm: fm)
        }

        for dir in sortDeepestFirst(createdDirectories) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if let contents = try? fm.contentsOfDirectory(atPath: dir.path), contents.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }
    }

    private static func sortDeepestFirst(_ directories: [URL]) -> [URL] {
        directories.sorted { lhs, rhs in
            let leftDepth = lhs.standardizedFileURL.pathComponents.count
            let rightDepth = rhs.standardizedFileURL.pathComponents.count
            if leftDepth != rightDepth {
                return leftDepth > rightDepth
            }
            return lhs.standardizedFileURL.path > rhs.standardizedFileURL.path
        }
    }

    private static func buildDirectoryURL(base: URL, components: [String]) -> URL {
        var url = base
        for component in components {
            url.append(path: component, directoryHint: .isDirectory)
        }
        return url
    }

    private static func buildFileURL(base: URL, relativeComponents: [String]) -> URL {
        var url = base
        let lastIndex = relativeComponents.index(before: relativeComponents.endIndex)
        for idx in relativeComponents.indices {
            let hint: URL.DirectoryHint = idx == lastIndex ? .notDirectory : .isDirectory
            url.append(path: relativeComponents[idx], directoryHint: hint)
        }
        return url
    }

    private static func isContained(_ candidate: URL, within root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        if candidatePath == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidatePath.hasPrefix(prefix)
    }

    private static func runDetached<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let work = Task.detached(priority: .userInitiated) {
            try operation()
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }
}
