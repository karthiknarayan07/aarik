import Foundation
import UniformTypeIdentifiers

/// High-level storage category used by the visual Storage Breakdown analyzer and chart.
public enum StorageCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case video
    case image
    case document
    case archive
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .video: "Videos"
        case .image: "Images & Screenshots"
        case .document: "PDFs & Documents"
        case .archive: "Archives & Installers"
        case .other: "Other Files"
        }
    }

    public var filterTitle: String {
        switch self {
        case .video: "Videos"
        case .image: "Images & Screenshots"
        case .document: "PDFs & Documents"
        case .archive: "Archives"
        case .other: "Other"
        }
    }

    public var systemImage: String {
        switch self {
        case .video: "film"
        case .image: "photo"
        case .document: "doc.text"
        case .archive: "archivebox"
        case .other: "doc"
        }
    }

    public var colorTag: String {
        switch self {
        case .video: "blue"
        case .image: "orange"
        case .document: "purple"
        case .archive: "indigo"
        case .other: "gray"
        }
    }
}

/// Aggregated space usage for a single `StorageCategory`.
public struct StorageCategoryBucket: Equatable, Identifiable, Sendable {
    public var id: StorageCategory { category }
    public let category: StorageCategory
    public let fileCount: Int
    public let totalBytes: Int64
    public let largestFiles: [URL]

    public init(category: StorageCategory, fileCount: Int, totalBytes: Int64, largestFiles: [URL]) {
        self.category = category
        self.fileCount = fileCount
        self.totalBytes = totalBytes
        self.largestFiles = largestFiles
    }
}

/// Aggregated size entry for an immediate child subfolder.
public struct FolderSizeEntry: Equatable, Identifiable, Sendable {
    public let id: URL
    public let folderURL: URL
    public let name: String
    public let totalBytes: Int64
    public let fileCount: Int

    public init(
        id: URL? = nil,
        folderURL: URL,
        name: String? = nil,
        totalBytes: Int64,
        fileCount: Int
    ) {
        self.id = id ?? folderURL.standardizedFileURL
        self.folderURL = folderURL
        self.name = name ?? folderURL.lastPathComponent
        self.totalBytes = totalBytes
        self.fileCount = fileCount
    }
}

/// One ranked regular file entry inside a `StorageBreakdownReport`.
public struct StorageFileEntry: Equatable, Identifiable, Hashable, Sendable {
    public var id: String { url.standardizedFileURL.path }
    public let url: URL
    public let byteSize: Int64
    public let category: StorageCategory
    public let modifiedDate: Date?

    public var name: String { url.lastPathComponent }

    public init(url: URL, byteSize: Int64, category: StorageCategory, modifiedDate: Date?) {
        self.url = url
        self.byteSize = byteSize
        self.category = category
        self.modifiedDate = modifiedDate
    }
}

/// Complete offline folder storage breakdown with category totals, top subfolders, and largest files.
public struct StorageBreakdownReport: Equatable, Sendable {
    public let rootURL: URL
    public let totalBytes: Int64
    public let totalFileCount: Int
    public let categories: [StorageCategoryBucket]
    public let topFolders: [FolderSizeEntry]
    public let largestFiles: [StorageFileEntry]
    public let categoryLargestEntries: [StorageCategory: [StorageFileEntry]]

    public init(
        rootURL: URL,
        totalBytes: Int64,
        totalFileCount: Int,
        categories: [StorageCategoryBucket],
        topFolders: [FolderSizeEntry],
        largestFiles: [StorageFileEntry],
        categoryLargestEntries: [StorageCategory: [StorageFileEntry]] = [:]
    ) {
        self.rootURL = rootURL
        self.totalBytes = totalBytes
        self.totalFileCount = totalFileCount
        self.categories = categories
        self.topFolders = topFolders
        self.largestFiles = largestFiles
        self.categoryLargestEntries = categoryLargestEntries
    }

    /// Returns the largest files matching `category`, or the top overall files when `category` is `nil`.
    public func largestFiles(for category: StorageCategory?) -> [StorageFileEntry] {
        guard let category else { return largestFiles }
        if let entries = categoryLargestEntries[category], !entries.isEmpty {
            return entries
        }
        return largestFiles.filter { $0.category == category }
    }

    /// Returns an updated report reflecting files that were moved to Trash without rescanning disk.
    public func removing(entries: [(id: String, url: URL, byteSize: Int64)]) -> StorageBreakdownReport {
        guard !entries.isEmpty else { return self }
        let removedIDs = Set(entries.map(\.id))

        var removedTotalBytes: Int64 = 0
        var removedCountByCategory: [StorageCategory: Int] = [:]
        var removedBytesByCategory: [StorageCategory: Int64] = [:]

        for entry in entries {
            let category = StorageBreakdownAnalyzer.categorize(url: entry.url)
            removedTotalBytes += entry.byteSize
            removedCountByCategory[category, default: 0] += 1
            removedBytesByCategory[category, default: 0] += entry.byteSize
        }

        let updatedCategories: [StorageCategoryBucket] = categories.compactMap { bucket in
            let deltaCount = removedCountByCategory[bucket.category, default: 0]
            let deltaBytes = removedBytesByCategory[bucket.category, default: 0]
            let nextCount = max(0, bucket.fileCount - deltaCount)
            guard nextCount > 0 else { return nil }
            let nextBytes = max(0, bucket.totalBytes - deltaBytes)
            let nextFiles = bucket.largestFiles.filter { !removedIDs.contains($0.standardizedFileURL.path) }
            return StorageCategoryBucket(
                category: bucket.category,
                fileCount: nextCount,
                totalBytes: nextBytes,
                largestFiles: nextFiles)
        }.sorted { lhs, rhs in
            if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            return lhs.category.rawValue < rhs.category.rawValue
        }

        let updatedFolders: [FolderSizeEntry] = topFolders.compactMap { folder in
            let folderPath = folder.folderURL.standardizedFileURL.path
            let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
            var deltaCount = 0
            var deltaBytes: Int64 = 0
            for entry in entries where entry.id.hasPrefix(prefix) {
                deltaCount += 1
                deltaBytes += entry.byteSize
            }
            let nextCount = max(0, folder.fileCount - deltaCount)
            guard nextCount > 0 else { return nil }
            return FolderSizeEntry(
                id: folder.id,
                folderURL: folder.folderURL,
                name: folder.name,
                totalBytes: max(0, folder.totalBytes - deltaBytes),
                fileCount: nextCount)
        }.sorted { lhs, rhs in
            if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            return lhs.name < rhs.name
        }

        let updatedLargest = largestFiles.filter { !removedIDs.contains($0.id) }
        var updatedCategoryEntries: [StorageCategory: [StorageFileEntry]] = [:]
        for (category, files) in categoryLargestEntries {
            let kept = files.filter { !removedIDs.contains($0.id) }
            if !kept.isEmpty {
                updatedCategoryEntries[category] = kept
            }
        }

        return StorageBreakdownReport(
            rootURL: rootURL,
            totalBytes: max(0, totalBytes - removedTotalBytes),
            totalFileCount: max(0, totalFileCount - entries.count),
            categories: updatedCategories,
            topFolders: updatedFolders,
            largestFiles: updatedLargest,
            categoryLargestEntries: updatedCategoryEntries)
    }
}

/// Offline, read-only directory walker that builds a `StorageBreakdownReport` without following symlinks.
public enum StorageBreakdownAnalyzer {
    private static let maxTopFolders = 12
    private static let maxLargestFiles = 25
    private static let maxCategoryLargestFiles = 10

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts",
        "wmv", "flv", "3gp", "mpg", "mpeg", "ts", "prores",
    ]
    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tiff",
        "tif", "bmp", "raw", "dng", "cr2", "cr3", "nef", "arw",
        "orf", "raf", "svg", "psd", "ico", "avif", "jxl",
    ]
    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "pages", "rtf", "rtfd", "txt", "md",
        "markdown", "xls", "xlsx", "numbers", "csv", "tsv", "ppt",
        "pptx", "key", "epub", "odt", "ods", "odp",
    ]
    private static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar",
        "dmg", "pkg", "iso", "xip", "cab", "deb", "rpm", "msi",
        "exe", "apk", "ipa",
    ]

    /// Categorizes a file URL purely by extension and `UTType` conformance without touching disk.
    public static func categorize(url: URL) -> StorageCategory {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return .other }

        if videoExtensions.contains(ext) { return .video }
        if imageExtensions.contains(ext) { return .image }
        if documentExtensions.contains(ext) { return .document }
        if archiveExtensions.contains(ext) { return .archive }

        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .movie) || type.conforms(to: .video) {
                return .video
            }
            if type.conforms(to: .image) {
                return .image
            }
            if type.conforms(to: .pdf) || type.conforms(to: .presentation)
                || type.conforms(to: .spreadsheet) || type.conforms(to: .rtf)
            {
                return .document
            }
            if type.conforms(to: .archive) || type.conforms(to: .diskImage) {
                return .archive
            }
        }
        return .other
    }

    /// Walks `folder` synchronously (safe to call off `@MainActor`), skipping symlinks and package internals.
    public static func analyze(
        folder: URL,
        progress: (@Sendable (Int) -> Void)? = nil
    ) throws -> StorageBreakdownReport {
        try analyzeSync(roots: [folder], progress: progress)
    }

    /// Walks one or more selected URLs off `@MainActor` and builds a unified `StorageBreakdownReport`.
    public static func analyze(
        urls: [URL],
        progress: (@Sendable (Int) -> Void)? = nil
    ) async throws -> StorageBreakdownReport {
        try await Task.detached(priority: .userInitiated) {
            try analyzeSync(roots: urls, progress: progress)
        }.value
    }

    // MARK: - Private Traversal

    private struct FolderAccumulator {
        let url: URL
        let name: String
        var totalBytes: Int64 = 0
        var fileCount: Int = 0
    }

    private struct CategoryAccumulator {
        var fileCount: Int = 0
        var totalBytes: Int64 = 0
        var topFiles: [StorageFileEntry] = []

        mutating func record(_ entry: StorageFileEntry, limit: Int) {
            fileCount += 1
            totalBytes += entry.byteSize
            insertSorted(entry, into: &topFiles, limit: limit)
        }
    }

    private static func analyzeSync(
        roots: [URL],
        progress: (@Sendable (Int) -> Void)?
    ) throws -> StorageBreakdownReport {
        guard let primaryRoot = roots.first else {
            return StorageBreakdownReport(
                rootURL: URL.temporaryDirectory,
                totalBytes: 0,
                totalFileCount: 0,
                categories: [],
                topFolders: [],
                largestFiles: [],
                categoryLargestEntries: [:])
        }

        let fm = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey,
        ]
        let keyList = Array(resourceKeys)

        var seenCanonicalPaths = Set<String>()
        var totalBytes: Int64 = 0
        var totalFileCount = 0
        var lastReportedCount = 0
        var categoryTotals: [StorageCategory: CategoryAccumulator] = [:]
        var folderTotals: [String: FolderAccumulator] = [:]
        var topFiles: [StorageFileEntry] = []

        let groupByTopLevelRoot = roots.count > 1

        func recordFile(
            url: URL,
            canonicalPath: String,
            byteSize: Int64,
            modifiedDate: Date?,
            subfolderURL: URL?,
            subfolderName: String?
        ) {
            guard seenCanonicalPaths.insert(canonicalPath).inserted else { return }
            let category = categorize(url: url)
            let entry = StorageFileEntry(
                url: url,
                byteSize: byteSize,
                category: category,
                modifiedDate: modifiedDate)

            totalBytes += byteSize
            totalFileCount += 1

            var bucket = categoryTotals[category] ?? CategoryAccumulator()
            bucket.record(entry, limit: maxCategoryLargestFiles)
            categoryTotals[category] = bucket

            insertSorted(entry, into: &topFiles, limit: maxLargestFiles)

            if let subfolderURL, let subfolderName {
                let key = subfolderURL.standardizedFileURL.path
                var acc = folderTotals[key] ?? FolderAccumulator(url: subfolderURL, name: subfolderName)
                acc.totalBytes += byteSize
                acc.fileCount += 1
                folderTotals[key] = acc
            }

            if let progress, totalFileCount <= 200 || totalFileCount % 100 == 0 {
                lastReportedCount = totalFileCount
                progress(totalFileCount)
            }
        }

        for root in roots {
            try Task.checkCancellation()
            let accessed = root.startAccessingSecurityScopedResource()
            defer { if accessed { root.stopAccessingSecurityScopedResource() } }

            let standardizedRoot = root.standardizedFileURL
            let resolvedRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolvedRoot.path, isDirectory: &isDir) else { continue }

            if !isDir.boolValue {
                let vals = try? resolvedRoot.resourceValues(forKeys: resourceKeys)
                guard vals?.isSymbolicLink != true, vals?.isRegularFile == true else { continue }
                let size = Int64(vals?.fileSize ?? 0)
                recordFile(
                    url: standardizedRoot,
                    canonicalPath: resolvedRoot.path,
                    byteSize: size,
                    modifiedDate: vals?.contentModificationDate,
                    subfolderURL: nil,
                    subfolderName: nil)
                continue
            }

            let rootComponents = resolvedRoot.pathComponents
            guard
                let enumerator = fm.enumerator(
                    at: resolvedRoot,
                    includingPropertiesForKeys: keyList,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }

            for case let itemURL as URL in enumerator {
                try Task.checkCancellation()
                let vals = try? itemURL.resourceValues(forKeys: resourceKeys)
                if vals?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }
                if vals?.isPackage == true || vals?.isDirectory == true {
                    continue
                }
                guard vals?.isRegularFile == true else { continue }

                let standardizedItem = itemURL.standardizedFileURL
                let itemComponents = standardizedItem.pathComponents
                let relativeComponents: ArraySlice<String>
                if itemComponents.count > rootComponents.count,
                    itemComponents.prefix(rootComponents.count).elementsEqual(rootComponents)
                {
                    relativeComponents = itemComponents.dropFirst(rootComponents.count)
                } else {
                    relativeComponents = []
                }

                let displayURL: URL
                if relativeComponents.isEmpty {
                    displayURL = standardizedItem
                } else {
                    var built = standardizedRoot
                    let lastIndex = relativeComponents.index(before: relativeComponents.endIndex)
                    for idx in relativeComponents.indices {
                        let hint: URL.DirectoryHint = idx == lastIndex ? .notDirectory : .isDirectory
                        built.append(path: relativeComponents[idx], directoryHint: hint)
                    }
                    displayURL = built
                }

                let subfolderURL: URL?
                let subfolderName: String?
                if groupByTopLevelRoot {
                    subfolderURL = standardizedRoot
                    subfolderName = standardizedRoot.lastPathComponent
                } else if relativeComponents.count >= 2, let firstComponent = relativeComponents.first {
                    subfolderURL = standardizedRoot.appending(path: firstComponent, directoryHint: .isDirectory)
                    subfolderName = firstComponent
                } else {
                    subfolderURL = nil
                    subfolderName = nil
                }

                let size = Int64(vals?.fileSize ?? 0)
                recordFile(
                    url: displayURL,
                    canonicalPath: standardizedItem.path,
                    byteSize: size,
                    modifiedDate: vals?.contentModificationDate,
                    subfolderURL: subfolderURL,
                    subfolderName: subfolderName)
            }
        }

        if let progress, totalFileCount != lastReportedCount {
            progress(totalFileCount)
        }

        let categories: [StorageCategoryBucket] = categoryTotals.compactMap { category, acc in
            guard acc.fileCount > 0 else { return nil }
            return StorageCategoryBucket(
                category: category,
                fileCount: acc.fileCount,
                totalBytes: acc.totalBytes,
                largestFiles: acc.topFiles.map(\.url))
        }.sorted { lhs, rhs in
            if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            return lhs.category.rawValue < rhs.category.rawValue
        }

        var categoryLargestEntries: [StorageCategory: [StorageFileEntry]] = [:]
        for (category, acc) in categoryTotals where !acc.topFiles.isEmpty {
            categoryLargestEntries[category] = acc.topFiles
        }

        let topFolders: [FolderSizeEntry] = folderTotals.values
            .filter { $0.fileCount > 0 }
            .sorted { lhs, rhs in
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
                return lhs.name < rhs.name
            }
            .prefix(maxTopFolders)
            .map { acc in
                FolderSizeEntry(
                    folderURL: acc.url,
                    name: acc.name,
                    totalBytes: acc.totalBytes,
                    fileCount: acc.fileCount)
            }

        return StorageBreakdownReport(
            rootURL: primaryRoot,
            totalBytes: totalBytes,
            totalFileCount: totalFileCount,
            categories: categories,
            topFolders: topFolders,
            largestFiles: topFiles,
            categoryLargestEntries: categoryLargestEntries)
    }

    private static func insertSorted(_ entry: StorageFileEntry, into list: inout [StorageFileEntry], limit: Int) {
        if list.count == limit, let last = list.last, !ranksBefore(entry, last) {
            return
        }
        let index = list.firstIndex { ranksBefore(entry, $0) } ?? list.endIndex
        list.insert(entry, at: index)
        if list.count > limit {
            list.removeLast()
        }
    }

    private static func ranksBefore(_ lhs: StorageFileEntry, _ rhs: StorageFileEntry) -> Bool {
        if lhs.byteSize != rhs.byteSize { return lhs.byteSize > rhs.byteSize }
        return lhs.id < rhs.id
    }
}
