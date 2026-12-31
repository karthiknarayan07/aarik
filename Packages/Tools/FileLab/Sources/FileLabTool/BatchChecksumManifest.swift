import AppCore
import CryptoKit
import Foundation
import MediaEngine

/// Hash algorithm supported for offline folder integrity manifests.
public enum ChecksumManifestAlgorithm: String, CaseIterable, Identifiable, Sendable {
    case sha256 = "sha256"
    case sha512 = "sha512"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sha256: "SHA-256"
        case .sha512: "SHA-512"
        }
    }

    public var fileExtension: String {
        switch self {
        case .sha256: "sha256"
        case .sha512: "sha512"
        }
    }

    public var expectedHexLength: Int {
        switch self {
        case .sha256: 64
        case .sha512: 128
        }
    }
}

/// One hashed file entry inside a folder integrity manifest.
public struct ChecksumManifestEntry: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let relativePath: String
    public let hexDigest: String
    public let byteSize: Int64

    public init(relativePath: String, hexDigest: String, byteSize: Int64) {
        self.id = relativePath
        self.relativePath = relativePath
        self.hexDigest = hexDigest
        self.byteSize = byteSize
    }
}

/// Summary report produced by generating an integrity manifest for a folder.
public struct ChecksumManifestReport: Equatable, Sendable {
    public let rootDirectory: URL
    public let algorithm: ChecksumManifestAlgorithm
    public let entries: [ChecksumManifestEntry]
    public let totalBytes: Int64
    public let skippedJunkCount: Int

    public init(
        rootDirectory: URL,
        algorithm: ChecksumManifestAlgorithm,
        entries: [ChecksumManifestEntry],
        totalBytes: Int64,
        skippedJunkCount: Int
    ) {
        self.rootDirectory = rootDirectory
        self.algorithm = algorithm
        self.entries = entries
        self.totalBytes = totalBytes
        self.skippedJunkCount = skippedJunkCount
    }

    public var fileCount: Int { entries.count }
}

/// Per-file outcome status during offline folder checksum verification.
public enum ChecksumVerificationStatus: String, CaseIterable, Identifiable, Equatable, Sendable {
    case verified
    case modified
    case missing
    case extra

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .verified: "Verified"
        case .modified: "Modified"
        case .missing: "Missing"
        case .extra: "Extra"
        }
    }

    public var systemImage: String {
        switch self {
        case .verified: "checkmark.circle.fill"
        case .modified: "exclamationmark.triangle.fill"
        case .missing: "minus.circle.fill"
        case .extra: "plus.circle.fill"
        }
    }
}

/// Verification result for one file compared against a checksum manifest.
public struct ChecksumVerificationItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let relativePath: String
    public let status: ChecksumVerificationStatus
    public let expectedDigest: String?
    public let actualDigest: String?
    public let byteSize: Int64?

    public init(
        relativePath: String,
        status: ChecksumVerificationStatus,
        expectedDigest: String? = nil,
        actualDigest: String? = nil,
        byteSize: Int64? = nil
    ) {
        self.id = relativePath
        self.relativePath = relativePath
        self.status = status
        self.expectedDigest = expectedDigest
        self.actualDigest = actualDigest
        self.byteSize = byteSize
    }
}

/// Aggregate verification audit comparing a folder on disk against a checksum manifest.
public struct ChecksumVerificationReport: Equatable, Sendable {
    public let rootDirectory: URL
    public let manifestURL: URL
    public let algorithm: ChecksumManifestAlgorithm
    public let items: [ChecksumVerificationItem]

    public init(
        rootDirectory: URL,
        manifestURL: URL,
        algorithm: ChecksumManifestAlgorithm,
        items: [ChecksumVerificationItem]
    ) {
        self.rootDirectory = rootDirectory
        self.manifestURL = manifestURL
        self.algorithm = algorithm
        self.items = items
    }

    public var verifiedCount: Int {
        items.count { $0.status == .verified }
    }

    public var modifiedCount: Int {
        items.count { $0.status == .modified }
    }

    public var missingCount: Int {
        items.count { $0.status == .missing }
    }

    public var extraCount: Int {
        items.count { $0.status == .extra }
    }

    public var isAllVerified: Bool {
        !items.isEmpty && modifiedCount == 0 && missingCount == 0 && extraCount == 0
    }
}

/// Errors thrown while generating, parsing, writing, or verifying folder checksum manifests.
public enum BatchChecksumManifestError: LocalizedError, Equatable, Sendable {
    case unreadableFolder
    case emptyFolder
    case invalidManifestFormat
    case unsafeManifestPath(String)
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableFolder:
            "The selected folder could not be opened for reading."
        case .emptyFolder:
            "No eligible files were found in the selected folder."
        case .invalidManifestFormat:
            "The manifest file is not in a valid SHA-256 or SHA-512 shasum format."
        case .unsafeManifestPath(let path):
            "Blocked unsafe manifest path \"\(path)\" to prevent directory traversal."
        case .outputCollisionLimitReached(let name):
            "Could not find an unused output filename for \"\(name)\"."
        }
    }
}

/// Streaming, parallel folder integrity manifest generator and offline checksum verifier.
public enum BatchChecksumManifestService: Sendable {
    private static let chunkSize = 1_048_576
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
    private static let macOSJunkFileNames: Set<String> = [
        ".DS_Store",
        ".Spotlight-V100",
        ".Trashes",
    ]

    private struct DiscoveredFile: Sendable {
        let relativePath: String
        let url: URL
    }

    private struct DirectoryScanResult: Sendable {
        let rootURL: URL
        let files: [DiscoveredFile]
        let skippedJunkCount: Int
    }

    private enum VerificationTaskItem: Sendable {
        case manifestEntry(relativePath: String, expectedDigest: String, fileURL: URL?)
        case extraFile(relativePath: String, fileURL: URL)

        var relativePath: String {
            switch self {
            case .manifestEntry(let path, _, _), .extraFile(let path, _):
                path
            }
        }
    }

    /// Returns true when a relative path represents macOS Finder or AppleDouble clutter.
    public static func isMacOSJunkPath(_ relativePath: String) -> Bool {
        let trimmed = relativePath.hasSuffix("/") && relativePath.count > 1
            ? String(relativePath.dropLast())
            : relativePath
        let components = trimmed.split(separator: "/")
        guard !components.isEmpty else { return false }

        for component in components where component == "__MACOSX" {
            return true
        }
        if let last = components.last {
            let name = String(last)
            if macOSJunkFileNames.contains(name) || name.hasPrefix("._") {
                return true
            }
        }
        return false
    }

    /// Streams `url` in 1 MB chunks to compute its lowercase hex digest and exact byte size.
    public static func streamDigest(
        of url: URL,
        algorithm: ChecksumManifestAlgorithm
    ) throws -> (hex: String, byteSize: Int64) {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        switch algorithm {
        case .sha256:
            var hasher = SHA256()
            let totalBytes = try streamChunks(from: handle) { chunk in
                hasher.update(data: chunk)
            }
            return (hexString(from: hasher.finalize()), totalBytes)

        case .sha512:
            var hasher = SHA512()
            let totalBytes = try streamChunks(from: handle) { chunk in
                hasher.update(data: chunk)
            }
            return (hexString(from: hasher.finalize()), totalBytes)
        }
    }

    /// Formats manifest entries in deterministic POSIX `shasum` / GNU coreutils format.
    public static func formatManifest(_ entries: [ChecksumManifestEntry]) -> String {
        guard !entries.isEmpty else { return "" }
        let sorted = entries.sorted { $0.relativePath < $1.relativePath }
        var output = ""
        output.reserveCapacity(sorted.count * 96)
        for entry in sorted {
            output.append(entry.hexDigest.lowercased())
            output.append("  ")
            output.append(entry.relativePath)
            output.append("\n")
        }
        return output
    }

    /// Parses standard `<hex>  <path>` and `<hex> *<path>` manifests while rejecting unsafe paths.
    public static func parseManifest(
        _ text: String
    ) throws -> (algorithm: ChecksumManifestAlgorithm, entries: [(relativePath: String, hexDigest: String)]) {
        let normalizedNewlines = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalizedNewlines.split(separator: "\n", omittingEmptySubsequences: false)

        var detectedAlgorithm: ChecksumManifestAlgorithm?
        var parsedEntries: [(relativePath: String, hexDigest: String)] = []
        var seenPaths: Set<String> = []

        for rawSubline in lines {
            let line = rawSubline.hasSuffix("\r") ? String(rawSubline.dropLast()) : String(rawSubline)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            guard let firstSpace = line.firstIndex(of: " ") else {
                throw BatchChecksumManifestError.invalidManifestFormat
            }
            let rawHex = String(line[..<firstSpace])
            guard isValidASCIIHex(rawHex) else {
                throw BatchChecksumManifestError.invalidManifestFormat
            }

            let lineAlgorithm: ChecksumManifestAlgorithm
            switch rawHex.count {
            case ChecksumManifestAlgorithm.sha256.expectedHexLength:
                lineAlgorithm = .sha256
            case ChecksumManifestAlgorithm.sha512.expectedHexLength:
                lineAlgorithm = .sha512
            default:
                throw BatchChecksumManifestError.invalidManifestFormat
            }

            if let existing = detectedAlgorithm, existing != lineAlgorithm {
                throw BatchChecksumManifestError.invalidManifestFormat
            }
            detectedAlgorithm = lineAlgorithm

            let secondIndex = line.index(after: firstSpace)
            guard secondIndex < line.endIndex else {
                throw BatchChecksumManifestError.invalidManifestFormat
            }
            let modeIndicator = line[secondIndex]
            guard modeIndicator == " " || modeIndicator == "*" else {
                throw BatchChecksumManifestError.invalidManifestFormat
            }

            let pathStart = line.index(after: secondIndex)
            guard pathStart < line.endIndex else {
                throw BatchChecksumManifestError.invalidManifestFormat
            }
            let rawPath = String(line[pathStart...])
            let safePath = try validateAndNormalizeManifestPath(rawPath)

            guard seenPaths.insert(safePath).inserted else {
                throw BatchChecksumManifestError.invalidManifestFormat
            }
            parsedEntries.append((relativePath: safePath, hexDigest: rawHex.lowercased()))
        }

        guard let algorithm = detectedAlgorithm, !parsedEntries.isEmpty else {
            throw BatchChecksumManifestError.invalidManifestFormat
        }
        return (algorithm: algorithm, entries: parsedEntries)
    }

    /// Renders a human-readable Markdown audit summary of a verification report.
    public static func renderVerificationMarkdown(_ report: ChecksumVerificationReport) -> String {
        let folderName = report.rootDirectory.lastPathComponent
        let manifestName = report.manifestURL.lastPathComponent
        let verdict = report.isAllVerified ? "All Verified" : "Issues Detected"

        var lines: [String] = [
            "# Folder Integrity Audit",
            "",
            "- **Folder:** `\(escapeMarkdownCode(folderName))`",
            "- **Manifest:** `\(escapeMarkdownCode(manifestName))`",
            "- **Algorithm:** \(report.algorithm.title)",
            "- **Result:** \(verdict)",
            "- **Summary:** \(report.verifiedCount) verified, \(report.modifiedCount) modified, "
                + "\(report.missingCount) missing, \(report.extraCount) extra",
            "",
            "| Status | Path | Size | Expected | Actual |",
            "| --- | --- | ---: | --- | --- |",
        ]

        for item in report.items {
            let escapedPath = item.relativePath.replacingOccurrences(of: "|", with: "\\|")
            let sizeText = item.byteSize.map { $0.formatted(.byteCount(style: .file)) } ?? "-"
            let expectedText = item.expectedDigest.map { "`\(abbreviateDigest($0))`" } ?? "-"
            let actualText = item.actualDigest.map { "`\(abbreviateDigest($0))`" } ?? "-"
            lines.append(
                "| \(item.status.title) | `\(escapedPath)` | \(sizeText) | \(expectedText) | \(actualText) |"
            )
        }

        return lines.joined(separator: "\n") + "\n"
    }

    /// Renders a standards-compliant CSV export of all items in a verification report.
    public static func renderVerificationCSV(_ report: ChecksumVerificationReport) -> String {
        var rows: [String] = ["status,relative_path,byte_size,expected_digest,actual_digest"]
        rows.reserveCapacity(report.items.count + 1)

        for item in report.items {
            let fields = [
                csvField(item.status.rawValue),
                csvField(item.relativePath),
                csvField(item.byteSize.map(String.init) ?? ""),
                csvField(item.expectedDigest ?? ""),
                csvField(item.actualDigest ?? ""),
            ]
            rows.append(fields.joined(separator: ","))
        }

        return rows.joined(separator: "\n") + "\n"
    }

    /// Walks `directory` off the main actor and hashes all eligible files in bounded parallel.
    @concurrent
    public static func generateManifest(
        for directory: URL,
        algorithm: ChecksumManifestAlgorithm = .sha256,
        skipMacOSJunk: Bool = true,
        policy: StudioBatchPolicy = .recommended(),
        onProgress: (@Sendable (StudioBatchProgress) async -> Void)? = nil
    ) async throws -> ChecksumManifestReport {
        try Task.checkCancellation()
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        let scan = try scanDirectory(directory, skipMacOSJunk: skipMacOSJunk)
        guard !scan.files.isEmpty else {
            throw BatchChecksumManifestError.emptyFolder
        }

        let entries = try await StudioBatchExecutor.mapOrdered(
            scan.files,
            policy: policy,
            onProgress: onProgress
        ) { _, file in
            let digest = try streamDigest(of: file.url, algorithm: algorithm)
            return ChecksumManifestEntry(
                relativePath: file.relativePath,
                hexDigest: digest.hex,
                byteSize: digest.byteSize
            )
        }

        let totalBytes = entries.reduce(Int64(0)) { $0 + $1.byteSize }
        return ChecksumManifestReport(
            rootDirectory: directory,
            algorithm: algorithm,
            entries: entries,
            totalBytes: totalBytes,
            skippedJunkCount: scan.skippedJunkCount
        )
    }

    /// Verifies `directory` against `manifestURL` in bounded parallel, detecting modified, missing, and extra files.
    @concurrent
    public static func verifyFolder(
        _ directory: URL,
        against manifestURL: URL,
        skipMacOSJunk: Bool = true,
        policy: StudioBatchPolicy = .recommended(),
        onProgress: (@Sendable (StudioBatchProgress) async -> Void)? = nil
    ) async throws -> ChecksumVerificationReport {
        try Task.checkCancellation()
        let accessedDir = directory.startAccessingSecurityScopedResource()
        let accessedManifest = manifestURL.startAccessingSecurityScopedResource()
        defer {
            if accessedManifest { manifestURL.stopAccessingSecurityScopedResource() }
            if accessedDir { directory.stopAccessingSecurityScopedResource() }
        }

        let scan = try scanDirectory(directory, skipMacOSJunk: skipMacOSJunk)

        let manifestText: String
        do {
            manifestText = try String(contentsOf: manifestURL, encoding: .utf8)
        } catch {
            throw BatchChecksumManifestError.invalidManifestFormat
        }
        let parsed = try parseManifest(manifestText)

        let canonicalRootPath = scan.rootURL.path(percentEncoded: false)
        let canonicalRootPrefix = canonicalRootPath.hasSuffix("/") ? canonicalRootPath : canonicalRootPath + "/"
        let canonicalManifestURL = manifestURL.resolvingSymlinksInPath().standardizedFileURL

        var manifestPaths: Set<String> = []
        manifestPaths.reserveCapacity(parsed.entries.count)
        var workItems: [VerificationTaskItem] = []
        workItems.reserveCapacity(parsed.entries.count + scan.files.count)

        for entry in parsed.entries {
            manifestPaths.insert(entry.relativePath)
            let targetURL = resolveContainedRegularFile(
                relativePath: entry.relativePath,
                under: scan.rootURL,
                canonicalRootPrefix: canonicalRootPrefix
            )
            workItems.append(
                .manifestEntry(
                    relativePath: entry.relativePath,
                    expectedDigest: entry.hexDigest,
                    fileURL: targetURL
                )
            )
        }

        for diskFile in scan.files where !manifestPaths.contains(diskFile.relativePath) {
            let resolvedDiskURL = diskFile.url.resolvingSymlinksInPath().standardizedFileURL
            if resolvedDiskURL == canonicalManifestURL {
                continue
            }
            workItems.append(.extraFile(relativePath: diskFile.relativePath, fileURL: diskFile.url))
        }

        workItems.sort { $0.relativePath < $1.relativePath }

        let algorithm = parsed.algorithm
        let items = try await StudioBatchExecutor.mapOrdered(
            workItems,
            policy: policy,
            onProgress: onProgress
        ) { _, taskItem in
            switch taskItem {
            case .manifestEntry(let relativePath, let expectedDigest, let fileURL):
                guard let fileURL else {
                    return ChecksumVerificationItem(
                        relativePath: relativePath,
                        status: .missing,
                        expectedDigest: expectedDigest,
                        actualDigest: nil,
                        byteSize: nil
                    )
                }
                let digest = try streamDigest(of: fileURL, algorithm: algorithm)
                let status: ChecksumVerificationStatus = digest.hex == expectedDigest ? .verified : .modified
                return ChecksumVerificationItem(
                    relativePath: relativePath,
                    status: status,
                    expectedDigest: expectedDigest,
                    actualDigest: digest.hex,
                    byteSize: digest.byteSize
                )

            case .extraFile(let relativePath, let fileURL):
                let digest = try streamDigest(of: fileURL, algorithm: algorithm)
                return ChecksumVerificationItem(
                    relativePath: relativePath,
                    status: .extra,
                    expectedDigest: nil,
                    actualDigest: digest.hex,
                    byteSize: digest.byteSize
                )
            }
        }

        return ChecksumVerificationReport(
            rootDirectory: directory,
            manifestURL: manifestURL,
            algorithm: algorithm,
            items: items
        )
    }

    /// Writes `content` atomically to a collision-free manifest file in `directory`.
    @concurrent
    public static func writeManifestFile(
        _ content: String,
        baseName: String,
        algorithm: ChecksumManifestAlgorithm,
        into directory: URL
    ) async throws -> URL {
        try Task.checkCancellation()
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let stem = sanitizeBaseName(baseName, algorithm: algorithm)
        let ext = algorithm.fileExtension
        let primaryFileName = "\(stem).\(ext)"
        let partialURL = directory.appending(path: ".\(primaryFileName).partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partialURL) }

        try Data(content.utf8).write(to: partialURL)

        for attempt in 1...10_000 {
            try Task.checkCancellation()
            let candidateName = attempt == 1 ? primaryFileName : "\(stem)-\(attempt).\(ext)"
            let candidateURL = directory.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            }
        }

        throw BatchChecksumManifestError.outputCollisionLimitReached(primaryFileName)
    }

    // MARK: - Private Helpers

    private static func streamChunks(
        from handle: FileHandle,
        onChunk: (Data) -> Void
    ) throws -> Int64 {
        var totalBytes: Int64 = 0
        while true {
            try Task.checkCancellation()
            let readCount = try autoreleasepool { () -> Int in
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                    return 0
                }
                onChunk(chunk)
                return chunk.count
            }
            if readCount == 0 { break }
            totalBytes += Int64(readCount)
        }
        return totalBytes
    }

    private static func hexString<D: Digest>(from digest: D) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(D.byteCount * 2)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func isValidASCIIHex(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        for byte in text.utf8 {
            let isDigit = byte >= 48 && byte <= 57
            let isUpper = byte >= 65 && byte <= 70
            let isLower = byte >= 97 && byte <= 102
            if !isDigit && !isUpper && !isLower {
                return false
            }
        }
        return true
    }

    private static func validateAndNormalizeManifestPath(_ rawPath: String) throws -> String {
        guard !rawPath.isEmpty else {
            throw BatchChecksumManifestError.invalidManifestFormat
        }
        if rawPath.hasPrefix("/") || rawPath.contains("\\") || rawPath.contains("\0") {
            throw BatchChecksumManifestError.unsafeManifestPath(rawPath)
        }

        var normalized = rawPath
        while normalized.hasPrefix("./") && normalized.count > 2 {
            normalized.removeFirst(2)
        }

        if normalized.isEmpty || normalized.hasPrefix("/") || normalized.hasSuffix("/") {
            throw BatchChecksumManifestError.unsafeManifestPath(rawPath)
        }

        let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty else {
            throw BatchChecksumManifestError.unsafeManifestPath(rawPath)
        }
        for component in components {
            if component.isEmpty || component == "." || component == ".." {
                throw BatchChecksumManifestError.unsafeManifestPath(rawPath)
            }
        }
        if let first = components.first, first.count == 2, first.last == ":", first.first?.isLetter == true {
            throw BatchChecksumManifestError.unsafeManifestPath(rawPath)
        }

        return normalized
    }

    private static func scanDirectory(
        _ directory: URL,
        skipMacOSJunk: Bool
    ) throws -> DirectoryScanResult {
        let rootURL = directory.resolvingSymlinksInPath().standardizedFileURL
        guard let rootValues = try? rootURL.resourceValues(forKeys: [.isDirectoryKey]),
            rootValues.isDirectory == true
        else {
            throw BatchChecksumManifestError.unreadableFolder
        }

        let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: resourceKeys,
            options: []
        ) else {
            throw BatchChecksumManifestError.unreadableFolder
        }

        let rootPath = rootURL.path(percentEncoded: false)
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var files: [DiscoveredFile] = []
        var skippedJunkCount = 0

        while let itemURL = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try? itemURL.resourceValues(forKeys: Set(resourceKeys))
            if values?.isSymbolicLink == true {
                continue
            }
            guard values?.isRegularFile == true else { continue }

            let itemPath = itemURL.standardizedFileURL.path(percentEncoded: false)
            guard itemPath.hasPrefix(rootPrefix) else { continue }
            let relativePath = String(itemPath.dropFirst(rootPrefix.count))
            guard !relativePath.isEmpty else { continue }

            if skipMacOSJunk && isMacOSJunkPath(relativePath) {
                skippedJunkCount += 1
                continue
            }
            files.append(DiscoveredFile(relativePath: relativePath, url: itemURL))
        }

        files.sort { $0.relativePath < $1.relativePath }
        return DirectoryScanResult(rootURL: rootURL, files: files, skippedJunkCount: skippedJunkCount)
    }

    private static func resolveContainedRegularFile(
        relativePath: String,
        under rootURL: URL,
        canonicalRootPrefix: String
    ) -> URL? {
        let candidate = rootURL.appending(path: relativePath)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }

        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        let resolvedPath = resolved.path(percentEncoded: false)
        guard resolvedPath.hasPrefix(canonicalRootPrefix) else { return nil }

        let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey])
        guard values?.isRegularFile == true else { return nil }
        return resolved
    }

    private static func sanitizeBaseName(_ rawName: String, algorithm: ChecksumManifestAlgorithm) -> String {
        var cleaned = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "/", with: "-")
        cleaned = cleaned.replacingOccurrences(of: ":", with: "-")
        let suffix = ".\(algorithm.fileExtension)"
        if cleaned.lowercased().hasSuffix(suffix) && cleaned.count > suffix.count {
            cleaned = String(cleaned.dropLast(suffix.count))
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? "checksums" : cleaned
    }

    private static func abbreviateDigest(_ hex: String) -> String {
        guard hex.count > 16 else { return hex }
        return "\(hex.prefix(12))…\(hex.suffix(6))"
    }

    private static func escapeMarkdownCode(_ text: String) -> String {
        text.replacingOccurrences(of: "`", with: "\\`")
    }

    private static func csvField(_ value: String) -> String {
        let needsQuotes = value.contains(",")
            || value.contains("\"")
            || value.contains("\n")
            || value.contains("\r")
        guard needsQuotes else { return value }
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
