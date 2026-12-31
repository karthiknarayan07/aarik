import CryptoKit
import Foundation
import MediaEngine

/// Classification of a relative file path across two compared folders.
public enum FolderDiffStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case onlyInLeft
    case onlyInRight
    case modified
    case identical

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .onlyInLeft: "Only in Left"
        case .onlyInRight: "Only in Right"
        case .modified: "Modified"
        case .identical: "Identical"
        }
    }

    public var systemImage: String {
        switch self {
        case .onlyInLeft: "arrow.right.circle.fill"
        case .onlyInRight: "arrow.left.circle.fill"
        case .modified: "exclamationmark.triangle.fill"
        case .identical: "checkmark.circle.fill"
        }
    }
}

/// One matched or unmatched relative file path between Left and Right folders.
public struct FolderDiffEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let status: FolderDiffStatus
    public let leftURL: URL?
    public let rightURL: URL?
    public let leftBytes: Int64?
    public let rightBytes: Int64?

    public var fileName: String {
        URL(filePath: relativePath).lastPathComponent
    }

    public var primaryURL: URL? {
        leftURL ?? rightURL
    }

    public init(
        relativePath: String,
        status: FolderDiffStatus,
        leftURL: URL?,
        rightURL: URL?,
        leftBytes: Int64?,
        rightBytes: Int64?
    ) {
        self.relativePath = relativePath
        self.status = status
        self.leftURL = leftURL
        self.rightURL = rightURL
        self.leftBytes = leftBytes
        self.rightBytes = rightBytes
    }
}

/// Complete comparison result for two folders with per-status counts and byte totals.
public struct FolderDiffReport: Equatable, Sendable {
    public let leftRoot: URL
    public let rightRoot: URL
    public let entries: [FolderDiffEntry]

    public init(leftRoot: URL, rightRoot: URL, entries: [FolderDiffEntry]) {
        self.leftRoot = leftRoot
        self.rightRoot = rightRoot
        self.entries = entries
    }

    public var onlyInLeftEntries: [FolderDiffEntry] {
        entries.filter { $0.status == .onlyInLeft }
    }

    public var onlyInRightEntries: [FolderDiffEntry] {
        entries.filter { $0.status == .onlyInRight }
    }

    public var modifiedEntries: [FolderDiffEntry] {
        entries.filter { $0.status == .modified }
    }

    public var identicalEntries: [FolderDiffEntry] {
        entries.filter { $0.status == .identical }
    }

    public var onlyInLeftCount: Int { onlyInLeftEntries.count }
    public var onlyInRightCount: Int { onlyInRightEntries.count }
    public var modifiedCount: Int { modifiedEntries.count }
    public var identicalCount: Int { identicalEntries.count }

    public var onlyInLeftBytes: Int64 {
        onlyInLeftEntries.reduce(0) { $0 + ($1.leftBytes ?? 0) }
    }

    public var onlyInRightBytes: Int64 {
        onlyInRightEntries.reduce(0) { $0 + ($1.rightBytes ?? 0) }
    }

    public var modifiedLeftBytes: Int64 {
        modifiedEntries.reduce(0) { $0 + ($1.leftBytes ?? 0) }
    }

    public var modifiedRightBytes: Int64 {
        modifiedEntries.reduce(0) { $0 + ($1.rightBytes ?? 0) }
    }

    public var modifiedBytes: Int64 {
        modifiedEntries.reduce(0) { $0 + ($1.leftBytes ?? $1.rightBytes ?? 0) }
    }

    public var identicalBytes: Int64 {
        identicalEntries.reduce(0) { $0 + ($1.rightBytes ?? $1.leftBytes ?? 0) }
    }

    public func entries(for status: FolderDiffStatus?) -> [FolderDiffEntry] {
        guard let status else { return entries }
        return entries.filter { $0.status == status }
    }

    public func count(for status: FolderDiffStatus) -> Int {
        switch status {
        case .onlyInLeft: onlyInLeftCount
        case .onlyInRight: onlyInRightCount
        case .modified: modifiedCount
        case .identical: identicalCount
        }
    }

    public func totalBytes(for status: FolderDiffStatus) -> Int64 {
        switch status {
        case .onlyInLeft: onlyInLeftBytes
        case .onlyInRight: onlyInRightBytes
        case .modified: modifiedBytes
        case .identical: identicalBytes
        }
    }

    /// Returns an updated report reflecting missing Left-only files copied into Right.
    public func markingCopiedToRight(copiedURLs: [URL], destinationRoot: URL) -> FolderDiffReport {
        guard !copiedURLs.isEmpty else { return self }
        let rootComponents = destinationRoot.standardizedFileURL.pathComponents
        var byRelativePath: [String: URL] = [:]
        for url in copiedURLs {
            let itemComponents = url.standardizedFileURL.pathComponents
            guard itemComponents.count > rootComponents.count,
                itemComponents.prefix(rootComponents.count).elementsEqual(rootComponents)
            else { continue }
            let relative = itemComponents.dropFirst(rootComponents.count)
                .joined(separator: "/")
                .precomposedStringWithCanonicalMapping
            byRelativePath[relative] = url
        }
        guard !byRelativePath.isEmpty else { return self }

        let updated = entries.map { entry -> FolderDiffEntry in
            guard entry.status == .onlyInLeft, let copiedURL = byRelativePath[entry.relativePath] else {
                return entry
            }
            return FolderDiffEntry(
                relativePath: entry.relativePath,
                status: .identical,
                leftURL: entry.leftURL,
                rightURL: copiedURL,
                leftBytes: entry.leftBytes,
                rightBytes: entry.leftBytes)
        }
        return FolderDiffReport(leftRoot: leftRoot, rightRoot: rightRoot, entries: updated)
    }

    /// Returns an updated report reflecting Right-side files moved to Trash while Left originals stay intact.
    public func removingTrashedRightCopies(standardizedPaths: Set<String>) -> FolderDiffReport {
        guard !standardizedPaths.isEmpty else { return self }
        let updated: [FolderDiffEntry] = entries.compactMap { entry in
            guard let rightURL = entry.rightURL,
                standardizedPaths.contains(rightURL.standardizedFileURL.path)
            else {
                return entry
            }
            guard let leftURL = entry.leftURL else {
                return nil
            }
            return FolderDiffEntry(
                relativePath: entry.relativePath,
                status: .onlyInLeft,
                leftURL: leftURL,
                rightURL: nil,
                leftBytes: entry.leftBytes,
                rightBytes: nil)
        }
        return FolderDiffReport(leftRoot: leftRoot, rightRoot: rightRoot, entries: updated)
    }
}

/// Errors thrown by `FolderDiffAnalyzer`.
public enum FolderDiffError: LocalizedError, Equatable, Sendable {
    case notADirectory(URL)
    case invalidRelativePath(String)
    case sameFolder

    public var errorDescription: String? {
        switch self {
        case .notADirectory(let url):
            "\(url.lastPathComponent) is not a readable folder."
        case .invalidRelativePath(let path):
            "Skipped unsafe relative path: \(path)."
        case .sameFolder:
            "Choose two different folders to compare."
        }
    }
}

/// Offline folder comparator and non-overwriting merge helper.
public enum FolderDiffAnalyzer {
    private struct IndexedFile {
        let url: URL
        let byteSize: Int64
    }

    /// Compares two folders synchronously (safe to call off `@MainActor`).
    /// Skips symlinks, `.DS_Store`, hidden files, and package internals. Checks `Task.checkCancellation()`.
    public static func compare(
        left: URL,
        right: URL,
        verifySameSizeWithHash: Bool = true,
        progress: (@Sendable (Int) -> Void)? = nil
    ) throws -> FolderDiffReport {
        let leftAccessed = left.startAccessingSecurityScopedResource()
        defer { if leftAccessed { left.stopAccessingSecurityScopedResource() } }
        let rightAccessed = right.startAccessingSecurityScopedResource()
        defer { if rightAccessed { right.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let standardizedLeft = left.standardizedFileURL
        let standardizedRight = right.standardizedFileURL
        let resolvedLeft = standardizedLeft.resolvingSymlinksInPath().standardizedFileURL
        let resolvedRight = standardizedRight.resolvingSymlinksInPath().standardizedFileURL

        var isLeftDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedLeft.path, isDirectory: &isLeftDir), isLeftDir.boolValue else {
            throw FolderDiffError.notADirectory(left)
        }
        var isRightDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedRight.path, isDirectory: &isRightDir), isRightDir.boolValue else {
            throw FolderDiffError.notADirectory(right)
        }

        var processedCount = 0
        var lastReportedCount = 0

        let leftFiles = try indexFolder(
            resolvedRoot: resolvedLeft,
            standardizedRoot: standardizedLeft,
            processedCount: &processedCount,
            lastReportedCount: &lastReportedCount,
            progress: progress)
        let rightFiles = try indexFolder(
            resolvedRoot: resolvedRight,
            standardizedRoot: standardizedRight,
            processedCount: &processedCount,
            lastReportedCount: &lastReportedCount,
            progress: progress)

        let allPaths = Set(leftFiles.keys).union(rightFiles.keys).sorted()
        var entries: [FolderDiffEntry] = []
        entries.reserveCapacity(allPaths.count)

        for relativePath in allPaths {
            try Task.checkCancellation()
            switch (leftFiles[relativePath], rightFiles[relativePath]) {
            case (let leftFile?, nil):
                entries.append(
                    FolderDiffEntry(
                        relativePath: relativePath,
                        status: .onlyInLeft,
                        leftURL: leftFile.url,
                        rightURL: nil,
                        leftBytes: leftFile.byteSize,
                        rightBytes: nil))
            case (nil, let rightFile?):
                entries.append(
                    FolderDiffEntry(
                        relativePath: relativePath,
                        status: .onlyInRight,
                        leftURL: nil,
                        rightURL: rightFile.url,
                        leftBytes: nil,
                        rightBytes: rightFile.byteSize))
            case (let leftFile?, let rightFile?):
                let status: FolderDiffStatus
                if leftFile.byteSize != rightFile.byteSize {
                    status = .modified
                } else if verifySameSizeWithHash {
                    if leftFile.byteSize == 0 {
                        status = .identical
                    } else {
                        let leftHash = try sha256Digest(of: leftFile.url)
                        let rightHash = try sha256Digest(of: rightFile.url)
                        status = leftHash == rightHash ? .identical : .modified
                    }
                } else {
                    status = .identical
                }
                entries.append(
                    FolderDiffEntry(
                        relativePath: relativePath,
                        status: status,
                        leftURL: leftFile.url,
                        rightURL: rightFile.url,
                        leftBytes: leftFile.byteSize,
                        rightBytes: rightFile.byteSize))
            case (nil, nil):
                break
            }
        }

        if let progress, processedCount != lastReportedCount {
            progress(processedCount)
        }

        return FolderDiffReport(leftRoot: left, rightRoot: right, entries: entries)
    }

    /// Safely copies missing files into their relative subpaths under `destinationRoot` without overwriting any
    /// existing destination file. Uses a hidden sibling partial and `AtomicOutput.moveWithoutReplacing`.
    public static func copyMissingFiles(
        _ entries: [FolderDiffEntry],
        to destinationRoot: URL
    ) throws -> [URL] {
        let destAccessed = destinationRoot.startAccessingSecurityScopedResource()
        defer { if destAccessed { destinationRoot.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let standardizedDest = destinationRoot.standardizedFileURL
        try fm.createDirectory(at: standardizedDest, withIntermediateDirectories: true)

        var isDir: ObjCBool = false
        let canonicalDestRoot = standardizedDest.resolvingSymlinksInPath().standardizedFileURL
        guard fm.fileExists(atPath: canonicalDestRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw FolderDiffError.notADirectory(destinationRoot)
        }

        var copiedURLs: [URL] = []

        for entry in entries {
            try Task.checkCancellation()

            let sourceURL: URL?
            switch entry.status {
            case .onlyInLeft:
                sourceURL = entry.leftURL
            case .onlyInRight:
                sourceURL = entry.rightURL
            case .modified, .identical:
                sourceURL = nil
            }
            guard let sourceURL else { continue }

            let components = try validatedRelativeComponents(from: entry.relativePath)
            let finalURL = buildDisplayURL(base: standardizedDest, relativeComponents: components)

            if fm.fileExists(atPath: finalURL.path) {
                continue
            }

            let parentDir = finalURL.deletingLastPathComponent()
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

            let canonicalParent = parentDir.resolvingSymlinksInPath().standardizedFileURL
            guard isContained(canonicalParent, within: canonicalDestRoot) else {
                throw FolderDiffError.invalidRelativePath(entry.relativePath)
            }

            let canonicalFinal = canonicalParent.appending(
                path: finalURL.lastPathComponent,
                directoryHint: .notDirectory)
            if fm.fileExists(atPath: canonicalFinal.path) {
                continue
            }

            let srcAccessed = sourceURL.startAccessingSecurityScopedResource()
            defer { if srcAccessed { sourceURL.stopAccessingSecurityScopedResource() } }

            let partialURL = parentDir.appending(
                path: ".\(finalURL.lastPathComponent).partial-\(UUID().uuidString)",
                directoryHint: .notDirectory)
            do {
                try fm.copyItem(at: sourceURL, to: partialURL)
                try AtomicOutput.moveWithoutReplacing(partialURL, to: finalURL)
                copiedURLs.append(finalURL)
            } catch let error as POSIXError where error.code == .EEXIST {
                try? fm.removeItem(at: partialURL)
                continue
            } catch {
                try? fm.removeItem(at: partialURL)
                throw error
            }
        }

        return copiedURLs
    }

    // MARK: - Private Helpers

    private static func indexFolder(
        resolvedRoot: URL,
        standardizedRoot: URL,
        processedCount: inout Int,
        lastReportedCount: inout Int,
        progress: (@Sendable (Int) -> Void)?
    ) throws -> [String: IndexedFile] {
        let fm = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .isHiddenKey,
            .fileSizeKey,
        ]
        let keyList = Array(resourceKeys)
        let rootComponents = resolvedRoot.pathComponents

        guard
            let enumerator = fm.enumerator(
                at: resolvedRoot,
                includingPropertiesForKeys: keyList,
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [:] }

        var indexed: [String: IndexedFile] = [:]

        for case let itemURL as URL in enumerator {
            try Task.checkCancellation()

            let name = itemURL.lastPathComponent
            let vals = try? itemURL.resourceValues(forKeys: resourceKeys)

            if name == ".DS_Store" || name.hasPrefix(".") || vals?.isHidden == true {
                if vals?.isDirectory == true || vals?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                }
                continue
            }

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
            guard itemComponents.count > rootComponents.count,
                itemComponents.prefix(rootComponents.count).elementsEqual(rootComponents)
            else { continue }

            let relativeComponents = Array(itemComponents.dropFirst(rootComponents.count))
            guard !relativeComponents.isEmpty else { continue }

            if relativeComponents.contains(where: { $0 == ".DS_Store" || $0.hasPrefix(".") }) {
                continue
            }

            let relativePath = relativeComponents.joined(separator: "/").precomposedStringWithCanonicalMapping
            let displayURL = buildDisplayURL(base: standardizedRoot, relativeComponents: relativeComponents)
            let byteSize = Int64(vals?.fileSize ?? 0)

            indexed[relativePath] = IndexedFile(url: displayURL, byteSize: byteSize)
            processedCount += 1

            if let progress, processedCount <= 200 || processedCount % 100 == 0 {
                lastReportedCount = processedCount
                progress(processedCount)
            }
        }

        return indexed
    }

    private static func sha256Digest(of url: URL) throws -> SHA256.Digest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize()
    }

    private static func buildDisplayURL(base: URL, relativeComponents: [String]) -> URL {
        var url = base
        let lastIndex = relativeComponents.index(before: relativeComponents.endIndex)
        for idx in relativeComponents.indices {
            let hint: URL.DirectoryHint = idx == lastIndex ? .notDirectory : .isDirectory
            url.append(path: relativeComponents[idx], directoryHint: hint)
        }
        return url
    }

    private static func validatedRelativeComponents(from relativePath: String) throws -> [String] {
        guard !relativePath.isEmpty,
            !relativePath.hasPrefix("/"),
            !relativePath.contains("\0")
        else {
            throw FolderDiffError.invalidRelativePath(relativePath)
        }
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty else {
            throw FolderDiffError.invalidRelativePath(relativePath)
        }
        for part in parts {
            if part.isEmpty || part == "." || part == ".." {
                throw FolderDiffError.invalidRelativePath(relativePath)
            }
        }
        return parts
    }

    private static func isContained(_ candidate: URL, within root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        if candidatePath == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidatePath.hasPrefix(prefix)
    }
}
