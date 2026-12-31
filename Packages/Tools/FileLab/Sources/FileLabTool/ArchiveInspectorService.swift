import Compression
import Foundation
import MediaEngine

/// Metadata for one entry inside a `.zip` archive parsed directly from its Central Directory.
public struct ZipArchiveEntry: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let fileName: String
    public let isDirectory: Bool
    public let compressedBytes: Int64
    public let uncompressedBytes: Int64
    public let compressionMethod: UInt16
    public let crc32: UInt32
    public let localHeaderOffset: UInt64
    public let isMacOSJunk: Bool

    public init(
        id: String,
        path: String,
        fileName: String,
        isDirectory: Bool,
        compressedBytes: Int64,
        uncompressedBytes: Int64,
        compressionMethod: UInt16,
        crc32: UInt32,
        localHeaderOffset: UInt64,
        isMacOSJunk: Bool
    ) {
        self.id = id
        self.path = path
        self.fileName = fileName
        self.isDirectory = isDirectory
        self.compressedBytes = compressedBytes
        self.uncompressedBytes = uncompressedBytes
        self.compressionMethod = compressionMethod
        self.crc32 = crc32
        self.localHeaderOffset = localHeaderOffset
        self.isMacOSJunk = isMacOSJunk
    }

    public var compressionRatioPercent: Int {
        guard !isDirectory, uncompressedBytes > 0 else { return 0 }
        let saved = uncompressedBytes - compressedBytes
        guard saved > 0 else { return 0 }
        let percent = (Double(saved) / Double(uncompressedBytes)) * 100.0
        return max(0, min(100, Int(percent.rounded())))
    }

    public var compressionMethodLabel: String {
        switch compressionMethod {
        case 0: "Stored"
        case 8: "Deflate"
        default: "Method \(compressionMethod)"
        }
    }
}

/// Summary of an inspected `.zip` archive read without unpacking payload bytes.
public struct ZipArchiveInspection: Equatable, Sendable {
    public let archiveURL: URL
    public let archiveName: String
    public let archiveByteSize: Int64
    public let entries: [ZipArchiveEntry]

    public init(
        archiveURL: URL,
        archiveName: String,
        archiveByteSize: Int64,
        entries: [ZipArchiveEntry]
    ) {
        self.archiveURL = archiveURL
        self.archiveName = archiveName
        self.archiveByteSize = archiveByteSize
        self.entries = entries
    }

    public var fileCount: Int {
        entries.count { !$0.isDirectory }
    }

    public var directoryCount: Int {
        entries.count { $0.isDirectory }
    }

    public var totalUncompressedBytes: Int64 {
        entries.reduce(0) { partial, entry in
            entry.isDirectory ? partial : partial + entry.uncompressedBytes
        }
    }

    public var junkCount: Int {
        entries.count { $0.isMacOSJunk }
    }

    public var junkBytes: Int64 {
        entries.reduce(0) { partial, entry in
            (entry.isMacOSJunk && !entry.isDirectory) ? partial + entry.uncompressedBytes : partial
        }
    }
}

/// Outcome of selectively extracting chosen entries from a `.zip` archive.
public struct ZipSelectiveExtractResult: Equatable, Sendable {
    public let extractedURLs: [URL]
    public let totalBytesWritten: Int64
    public let skippedJunkCount: Int

    public init(extractedURLs: [URL], totalBytesWritten: Int64, skippedJunkCount: Int) {
        self.extractedURLs = extractedURLs
        self.totalBytesWritten = totalBytesWritten
        self.skippedJunkCount = skippedJunkCount
    }
}

/// Errors thrown while inspecting or selectively extracting a `.zip` archive.
public enum ArchiveInspectorError: LocalizedError, Equatable, Sendable {
    case unreadableArchive
    case notAZipArchive
    case unsupportedCompressionMethod(UInt16)
    case unsafeEntryPath(String)
    case corruptEntryData(String)
    case checksumMismatch(String)
    case nothingSelected

    public var errorDescription: String? {
        switch self {
        case .unreadableArchive:
            "The archive file could not be opened for reading."
        case .notAZipArchive:
            "The selected file is not a valid ZIP archive."
        case .unsupportedCompressionMethod(let method):
            "Compression method \(method) is not supported. Only Stored and Deflate entries can be extracted."
        case .unsafeEntryPath(let path):
            "Blocked unsafe archive path \"\(path)\" to prevent directory traversal."
        case .corruptEntryData(let path):
            "Could not decompress \"\(path)\". The entry data may be damaged or encrypted."
        case .checksumMismatch(let path):
            "CRC-32 checksum verification failed for \"\(path)\"."
        case .nothingSelected:
            "Select at least one extractable file before extracting."
        }
    }
}

/// Pure-Swift cross-platform `.zip` Central Directory inspector and selective raw-Deflate extractor.
public enum ArchiveInspectorService: Sendable {
    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4B50
    private static let zip64EOCDSignature: UInt32 = 0x0606_4B50
    private static let centralDirectorySignature: UInt32 = 0x0201_4B50
    private static let localHeaderSignature: UInt32 = 0x0403_4B50

    private static let minEOCDLength = 22
    private static let maxCommentLength = 65_535
    private static let zip64LocatorLength = 20
    private static let minZip64EOCDLength = 56
    private static let centralDirectoryFixedLength = 46
    private static let localHeaderFixedLength = 30
    private static let deflateChunkSize = 65_536

    private static let macOSJunkFileNames: Set<String> = [
        ".DS_Store",
        ".Spotlight-V100",
        ".Trashes",
    ]

    private static let crc32Table: [UInt32] = {
        (0..<256).map { index in
            var value = UInt32(index)
            for _ in 0..<8 {
                if (value & 1) != 0 {
                    value = (value >> 1) ^ 0xEDB8_8320
                } else {
                    value >>= 1
                }
            }
            return value
        }
    }()

    /// Returns true when `path` represents macOS metadata clutter (`.DS_Store`, `__MACOSX/…`, `._*`).
    public static func isMacOSJunkPath(_ path: String) -> Bool {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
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

    /// Validates that an archive entry path is a clean relative path free of Zip-Slip traversal sequences.
    public static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else {
            return false
        }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard !trimmed.isEmpty else { return false }

        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty else { return false }
        guard !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return false
        }
        if let first = components.first, first.count == 2, first.last == ":", first.first?.isLetter == true {
            return false
        }
        return true
    }

    /// Computes the standard IEEE 802.3 CRC-32 checksum of `data`.
    public static func crc32(of data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { rawBuffer in
            for byte in rawBuffer {
                let tableIndex = Int((crc ^ UInt32(byte)) & 0xFF)
                crc = (crc >> 8) ^ crc32Table[tableIndex]
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    /// Parses the archive's End of Central Directory and Central Directory records without reading payload bytes.
    @concurrent
    public static func inspectZip(at url: URL) async throws -> ZipArchiveInspection {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        return try parseZip(at: url)
    }

    /// Selectively seeks to and extracts only the requested entries, verifying paths, CRC-32, and atomic writes.
    @concurrent
    public static func extractEntries(
        _ entryPaths: Set<String>,
        from archiveURL: URL,
        into destinationDirectory: URL,
        flattenFolders: Bool = false,
        skipMacOSJunk: Bool = true
    ) async throws -> ZipSelectiveExtractResult {
        try Task.checkCancellation()
        guard !entryPaths.isEmpty else { throw ArchiveInspectorError.nothingSelected }

        let archiveAccessed = archiveURL.startAccessingSecurityScopedResource()
        defer { if archiveAccessed { archiveURL.stopAccessingSecurityScopedResource() } }

        let destAccessed = destinationDirectory.startAccessingSecurityScopedResource()
        defer { if destAccessed { destinationDirectory.stopAccessingSecurityScopedResource() } }

        let inspection = try parseZip(at: archiveURL)
        try Task.checkCancellation()

        var targets: [ZipArchiveEntry] = []
        var skippedJunkCount = 0
        for entry in inspection.entries {
            guard !entry.isDirectory else { continue }
            guard entryPaths.contains(entry.id) || entryPaths.contains(entry.path) else { continue }
            if skipMacOSJunk && entry.isMacOSJunk {
                skippedJunkCount += 1
                continue
            }
            guard isSafeRelativePath(entry.path) else {
                throw ArchiveInspectorError.unsafeEntryPath(entry.path)
            }
            targets.append(entry)
        }

        guard !targets.isEmpty else { throw ArchiveInspectorError.nothingSelected }

        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let canonicalDestination = destinationDirectory.standardizedFileURL.path
        let canonicalDestinationPrefix =
            canonicalDestination.hasSuffix("/") ? canonicalDestination : canonicalDestination + "/"

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: archiveURL)
        } catch {
            throw ArchiveInspectorError.unreadableArchive
        }
        defer { try? handle.close() }

        let archiveLength = UInt64(max(0, inspection.archiveByteSize))
        var extractedURLs: [URL] = []
        var totalBytesWritten: Int64 = 0

        for entry in targets {
            try Task.checkCancellation()
            let payloadData = try readAndVerifyEntryPayload(
                entry,
                from: handle,
                archiveLength: archiveLength
            )
            try Task.checkCancellation()

            let (targetParent, baseFileName) = try resolveDestination(
                for: entry,
                rootDirectory: destinationDirectory,
                canonicalRoot: canonicalDestination,
                canonicalRootPrefix: canonicalDestinationPrefix,
                flattenFolders: flattenFolders
            )
            try FileManager.default.createDirectory(at: targetParent, withIntermediateDirectories: true)

            let finalURL = try writeAtomicallyCollisionFree(
                data: payloadData,
                baseFileName: baseFileName,
                into: targetParent
            )
            extractedURLs.append(finalURL)
            totalBytesWritten += Int64(payloadData.count)
        }

        return ZipSelectiveExtractResult(
            extractedURLs: extractedURLs,
            totalBytesWritten: totalBytesWritten,
            skippedJunkCount: skippedJunkCount
        )
    }

    /// Builds a valid Stored and/or raw-Deflate `.zip` archive on both macOS and iOS for testing and verification.
    public static func makeTestZip(
        entries: [(path: String, data: Data, compress: Bool)],
        at url: URL
    ) throws {
        struct PendingCentralRecord {
            let nameData: Data
            let isDirectory: Bool
            let method: UInt16
            let crc: UInt32
            let compressedSize: UInt32
            let uncompressedSize: UInt32
            let localHeaderOffset: UInt32
        }

        var archive = Data()
        var records: [PendingCentralRecord] = []
        records.reserveCapacity(entries.count)

        for entry in entries {
            let isDirectory = entry.path.hasSuffix("/")
            let nameData = Data(entry.path.utf8)
            let rawData = isDirectory ? Data() : entry.data
            let entryCRC = crc32(of: rawData)

            let method: UInt16
            let payload: Data
            if entry.compress && !isDirectory {
                method = 8
                payload = try deflateRaw(rawData)
            } else {
                method = 0
                payload = rawData
            }

            let localOffset = UInt32(archive.count)
            let compressedSize = UInt32(payload.count)
            let uncompressedSize = UInt32(rawData.count)

            // Local File Header (30 bytes + filename + payload)
            appendUInt32LE(localHeaderSignature, to: &archive)
            appendUInt16LE(20, to: &archive)  // version needed to extract (2.0)
            appendUInt16LE(0x0800, to: &archive)  // UTF-8 filename flag
            appendUInt16LE(method, to: &archive)
            appendUInt16LE(0, to: &archive)  // mod time
            appendUInt16LE(0, to: &archive)  // mod date
            appendUInt32LE(entryCRC, to: &archive)
            appendUInt32LE(compressedSize, to: &archive)
            appendUInt32LE(uncompressedSize, to: &archive)
            appendUInt16LE(UInt16(nameData.count), to: &archive)
            appendUInt16LE(0, to: &archive)  // extra field length
            archive.append(nameData)
            archive.append(payload)

            records.append(
                PendingCentralRecord(
                    nameData: nameData,
                    isDirectory: isDirectory,
                    method: method,
                    crc: entryCRC,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localOffset
                )
            )
        }

        let centralDirectoryOffset = UInt32(archive.count)
        for record in records {
            // Central Directory File Header (46 bytes + filename)
            appendUInt32LE(centralDirectorySignature, to: &archive)
            appendUInt16LE(0x0314, to: &archive)  // UNIX, version 2.0
            appendUInt16LE(20, to: &archive)  // version needed
            appendUInt16LE(0x0800, to: &archive)  // UTF-8 flag
            appendUInt16LE(record.method, to: &archive)
            appendUInt16LE(0, to: &archive)  // mod time
            appendUInt16LE(0, to: &archive)  // mod date
            appendUInt32LE(record.crc, to: &archive)
            appendUInt32LE(record.compressedSize, to: &archive)
            appendUInt32LE(record.uncompressedSize, to: &archive)
            appendUInt16LE(UInt16(record.nameData.count), to: &archive)
            appendUInt16LE(0, to: &archive)  // extra length
            appendUInt16LE(0, to: &archive)  // comment length
            appendUInt16LE(0, to: &archive)  // disk number start
            appendUInt16LE(0, to: &archive)  // internal attributes
            let externalAttributes: UInt32 = record.isDirectory ? (0o040755 << 16) : (0o100644 << 16)
            appendUInt32LE(externalAttributes, to: &archive)
            appendUInt32LE(record.localHeaderOffset, to: &archive)
            archive.append(record.nameData)
        }

        let centralDirectorySize = UInt32(archive.count) - centralDirectoryOffset

        // End of Central Directory Record (22 bytes)
        appendUInt32LE(eocdSignature, to: &archive)
        appendUInt16LE(0, to: &archive)  // disk number
        appendUInt16LE(0, to: &archive)  // disk with central directory
        appendUInt16LE(UInt16(records.count), to: &archive)
        appendUInt16LE(UInt16(records.count), to: &archive)
        appendUInt32LE(centralDirectorySize, to: &archive)
        appendUInt32LE(centralDirectoryOffset, to: &archive)
        appendUInt16LE(0, to: &archive)  // comment length

        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let partialURL = parent.appending(path: ".\(url.lastPathComponent).partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partialURL) }
        try archive.write(to: partialURL)
        try AtomicOutput.moveWithoutReplacing(partialURL, to: url)
    }

    // MARK: - Central Directory Parsing

    private struct CentralDirectoryLocation {
        let entryCount: UInt64
        let directorySize: UInt64
        let directoryOffset: UInt64
    }

    private static func parseZip(at url: URL) throws -> ZipArchiveInspection {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ArchiveInspectorError.unreadableArchive
        }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            throw ArchiveInspectorError.unreadableArchive
        }

        guard fileSize >= UInt64(minEOCDLength) else {
            throw ArchiveInspectorError.notAZipArchive
        }

        let location = try locateCentralDirectory(in: handle, fileSize: fileSize)
        guard location.directoryOffset <= fileSize,
            location.directorySize <= fileSize - location.directoryOffset,
            let directoryByteCount = Int(exactly: location.directorySize)
        else {
            throw ArchiveInspectorError.notAZipArchive
        }

        let centralDirectoryData: Data
        if directoryByteCount == 0 {
            centralDirectoryData = Data()
        } else {
            centralDirectoryData = try readExactBytes(
                from: handle,
                offset: location.directoryOffset,
                count: directoryByteCount
            )
        }

        let bytes = [UInt8](centralDirectoryData)
        var cursor = 0
        var entries: [ZipArchiveEntry] = []
        var seenIDs: Set<String> = []
        let expectedCount = Int(min(location.entryCount, UInt64(Int.max)))
        entries.reserveCapacity(min(expectedCount, 4096))

        for _ in 0..<expectedCount {
            try Task.checkCancellation()
            guard cursor + centralDirectoryFixedLength <= bytes.count else {
                throw ArchiveInspectorError.notAZipArchive
            }
            guard readUInt32LE(bytes, at: cursor) == centralDirectorySignature else {
                throw ArchiveInspectorError.notAZipArchive
            }

            let compressionMethod = readUInt16LE(bytes, at: cursor + 10)
            let crc = readUInt32LE(bytes, at: cursor + 16)
            let compressedSize32 = readUInt32LE(bytes, at: cursor + 20)
            let uncompressedSize32 = readUInt32LE(bytes, at: cursor + 24)
            let fileNameLength = Int(readUInt16LE(bytes, at: cursor + 28))
            let extraFieldLength = Int(readUInt16LE(bytes, at: cursor + 30))
            let commentLength = Int(readUInt16LE(bytes, at: cursor + 32))
            let localHeaderOffset32 = readUInt32LE(bytes, at: cursor + 42)

            let nameStart = cursor + centralDirectoryFixedLength
            let extraStart = nameStart + fileNameLength
            let commentStart = extraStart + extraFieldLength
            let nextRecordOffset = commentStart + commentLength
            guard nextRecordOffset <= bytes.count else {
                throw ArchiveInspectorError.notAZipArchive
            }

            let nameData = Data(bytes[nameStart..<extraStart])
            let rawPath =
                String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""

            let resolvedSizes = resolveZip64Fields(
                extraBytes: bytes,
                extraStart: extraStart,
                extraLength: extraFieldLength,
                uncompressedSize32: uncompressedSize32,
                compressedSize32: compressedSize32,
                localHeaderOffset32: localHeaderOffset32
            )

            let normalizedPath = normalizeEntryPath(rawPath)
            let isDirectory = normalizedPath.hasSuffix("/")
            let fileName = extractFileName(from: normalizedPath)
            let entryID = normalizedPath

            if seenIDs.insert(entryID).inserted {
                entries.append(
                    ZipArchiveEntry(
                        id: entryID,
                        path: normalizedPath,
                        fileName: fileName,
                        isDirectory: isDirectory,
                        compressedBytes: Int64(clamping: resolvedSizes.compressed),
                        uncompressedBytes: Int64(clamping: resolvedSizes.uncompressed),
                        compressionMethod: compressionMethod,
                        crc32: crc,
                        localHeaderOffset: resolvedSizes.localHeaderOffset,
                        isMacOSJunk: isMacOSJunkPath(normalizedPath)
                    )
                )
            }

            cursor = nextRecordOffset
        }

        return ZipArchiveInspection(
            archiveURL: url,
            archiveName: url.lastPathComponent,
            archiveByteSize: Int64(clamping: fileSize),
            entries: entries
        )
    }

    private static func locateCentralDirectory(
        in handle: FileHandle,
        fileSize: UInt64
    ) throws -> CentralDirectoryLocation {
        let maxTail = UInt64(minEOCDLength + maxCommentLength)
        let tailLength = Int(min(fileSize, maxTail))
        let tailOffset = fileSize - UInt64(tailLength)
        let tailData = try readExactBytes(from: handle, offset: tailOffset, count: tailLength)
        let tailBytes = [UInt8](tailData)

        var eocdIndex: Int?
        var searchIndex = tailBytes.count - minEOCDLength
        while searchIndex >= 0 {
            if readUInt32LE(tailBytes, at: searchIndex) == eocdSignature {
                let commentLength = Int(readUInt16LE(tailBytes, at: searchIndex + 20))
                if searchIndex + minEOCDLength + commentLength == tailBytes.count {
                    eocdIndex = searchIndex
                    break
                }
            }
            searchIndex -= 1
        }

        guard let eocdPos = eocdIndex else {
            throw ArchiveInspectorError.notAZipArchive
        }

        let entryCount16 = readUInt16LE(tailBytes, at: eocdPos + 10)
        let directorySize32 = readUInt32LE(tailBytes, at: eocdPos + 12)
        let directoryOffset32 = readUInt32LE(tailBytes, at: eocdPos + 16)

        let needsZip64 =
            entryCount16 == UInt16.max
            || directorySize32 == UInt32.max
            || directoryOffset32 == UInt32.max

        if needsZip64 {
            let eocdFileOffset = tailOffset + UInt64(eocdPos)
            guard eocdFileOffset >= UInt64(zip64LocatorLength) else {
                throw ArchiveInspectorError.notAZipArchive
            }
            let locatorOffset = eocdFileOffset - UInt64(zip64LocatorLength)
            let locatorData = try readExactBytes(
                from: handle,
                offset: locatorOffset,
                count: zip64LocatorLength
            )
            let locatorBytes = [UInt8](locatorData)
            guard readUInt32LE(locatorBytes, at: 0) == zip64LocatorSignature else {
                throw ArchiveInspectorError.notAZipArchive
            }

            let zip64EOCDOffset = readUInt64LE(locatorBytes, at: 8)
            guard zip64EOCDOffset <= fileSize,
                fileSize - zip64EOCDOffset >= UInt64(minZip64EOCDLength)
            else {
                throw ArchiveInspectorError.notAZipArchive
            }

            let zip64Data = try readExactBytes(
                from: handle,
                offset: zip64EOCDOffset,
                count: minZip64EOCDLength
            )
            let zip64Bytes = [UInt8](zip64Data)
            guard readUInt32LE(zip64Bytes, at: 0) == zip64EOCDSignature else {
                throw ArchiveInspectorError.notAZipArchive
            }

            let totalEntries = readUInt64LE(zip64Bytes, at: 32)
            let directorySize = readUInt64LE(zip64Bytes, at: 40)
            let directoryOffset = readUInt64LE(zip64Bytes, at: 48)
            return CentralDirectoryLocation(
                entryCount: totalEntries,
                directorySize: directorySize,
                directoryOffset: directoryOffset
            )
        }

        return CentralDirectoryLocation(
            entryCount: UInt64(entryCount16),
            directorySize: UInt64(directorySize32),
            directoryOffset: UInt64(directoryOffset32)
        )
    }

    private static func resolveZip64Fields(
        extraBytes: [UInt8],
        extraStart: Int,
        extraLength: Int,
        uncompressedSize32: UInt32,
        compressedSize32: UInt32,
        localHeaderOffset32: UInt32
    ) -> (uncompressed: UInt64, compressed: UInt64, localHeaderOffset: UInt64) {
        var uncompressed = UInt64(uncompressedSize32)
        var compressed = UInt64(compressedSize32)
        var localOffset = UInt64(localHeaderOffset32)

        guard uncompressedSize32 == UInt32.max
            || compressedSize32 == UInt32.max
            || localHeaderOffset32 == UInt32.max
        else {
            return (uncompressed, compressed, localOffset)
        }

        let extraEnd = extraStart + extraLength
        var cursor = extraStart
        while cursor + 4 <= extraEnd {
            let headerID = readUInt16LE(extraBytes, at: cursor)
            let fieldSize = Int(readUInt16LE(extraBytes, at: cursor + 2))
            let fieldStart = cursor + 4
            let fieldEnd = fieldStart + fieldSize
            guard fieldEnd <= extraEnd else { break }

            if headerID == 0x0001 {
                var fieldCursor = fieldStart
                if uncompressedSize32 == UInt32.max, fieldCursor + 8 <= fieldEnd {
                    uncompressed = readUInt64LE(extraBytes, at: fieldCursor)
                    fieldCursor += 8
                }
                if compressedSize32 == UInt32.max, fieldCursor + 8 <= fieldEnd {
                    compressed = readUInt64LE(extraBytes, at: fieldCursor)
                    fieldCursor += 8
                }
                if localHeaderOffset32 == UInt32.max, fieldCursor + 8 <= fieldEnd {
                    localOffset = readUInt64LE(extraBytes, at: fieldCursor)
                }
                break
            }
            cursor = fieldEnd
        }

        return (uncompressed, compressed, localOffset)
    }

    // MARK: - Payload Extraction & Compression

    private static func readAndVerifyEntryPayload(
        _ entry: ZipArchiveEntry,
        from handle: FileHandle,
        archiveLength: UInt64
    ) throws -> Data {
        guard entry.compressionMethod == 0 || entry.compressionMethod == 8 else {
            throw ArchiveInspectorError.unsupportedCompressionMethod(entry.compressionMethod)
        }
        guard entry.compressedBytes >= 0, entry.uncompressedBytes >= 0 else {
            throw ArchiveInspectorError.corruptEntryData(entry.path)
        }
        guard entry.localHeaderOffset <= archiveLength,
            archiveLength - entry.localHeaderOffset >= UInt64(localHeaderFixedLength)
        else {
            throw ArchiveInspectorError.corruptEntryData(entry.path)
        }

        let headerData = try readExactBytes(
            from: handle,
            offset: entry.localHeaderOffset,
            count: localHeaderFixedLength
        )
        let headerBytes = [UInt8](headerData)
        guard readUInt32LE(headerBytes, at: 0) == localHeaderSignature else {
            throw ArchiveInspectorError.corruptEntryData(entry.path)
        }

        let flags = readUInt16LE(headerBytes, at: 6)
        if (flags & 0x0001) != 0 {
            throw ArchiveInspectorError.corruptEntryData(entry.path)
        }

        let localNameLength = UInt64(readUInt16LE(headerBytes, at: 26))
        let localExtraLength = UInt64(readUInt16LE(headerBytes, at: 28))
        let headerSpan = UInt64(localHeaderFixedLength) + localNameLength + localExtraLength
        guard headerSpan <= archiveLength - entry.localHeaderOffset else {
            throw ArchiveInspectorError.corruptEntryData(entry.path)
        }

        let payloadOffset = entry.localHeaderOffset + headerSpan
        let compressedCount = UInt64(entry.compressedBytes)
        guard compressedCount <= archiveLength - payloadOffset,
            let readCount = Int(exactly: compressedCount)
        else {
            throw ArchiveInspectorError.corruptEntryData(entry.path)
        }

        let compressedData: Data
        if readCount == 0 {
            compressedData = Data()
        } else {
            compressedData = try readExactBytes(from: handle, offset: payloadOffset, count: readCount)
        }

        let payloadData: Data
        if entry.compressionMethod == 0 {
            guard Int64(compressedData.count) == entry.uncompressedBytes else {
                throw ArchiveInspectorError.corruptEntryData(entry.path)
            }
            payloadData = compressedData
        } else {
            payloadData = try inflateRawDeflate(
                compressedData,
                expectedSize: entry.uncompressedBytes,
                entryPath: entry.path
            )
        }

        let actualCRC = crc32(of: payloadData)
        guard actualCRC == entry.crc32 else {
            throw ArchiveInspectorError.checksumMismatch(entry.path)
        }
        return payloadData
    }

    private static func inflateRawDeflate(
        _ compressed: Data,
        expectedSize: Int64,
        entryPath: String
    ) throws -> Data {
        guard !compressed.isEmpty, expectedSize >= 0 else {
            throw ArchiveInspectorError.corruptEntryData(entryPath)
        }

        let streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPointer.deallocate() }

        let initStatus = compression_stream_init(
            streamPointer,
            COMPRESSION_STREAM_DECODE,
            COMPRESSION_ZLIB
        )
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw ArchiveInspectorError.corruptEntryData(entryPath)
        }
        defer { compression_stream_destroy(streamPointer) }

        var output = Data()
        output.reserveCapacity(Int(min(expectedSize, 16_777_216)))
        var chunkBuffer = [UInt8](repeating: 0, count: deflateChunkSize)
        let finalizeFlag = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)

        try compressed.withUnsafeBytes { rawInput in
            guard let sourceBase = rawInput.bindMemory(to: UInt8.self).baseAddress else {
                throw ArchiveInspectorError.corruptEntryData(entryPath)
            }
            streamPointer.pointee.src_ptr = sourceBase
            streamPointer.pointee.src_size = compressed.count

            try chunkBuffer.withUnsafeMutableBufferPointer { dstBuffer in
                guard let dstBase = dstBuffer.baseAddress else {
                    throw ArchiveInspectorError.corruptEntryData(entryPath)
                }

                while true {
                    try Task.checkCancellation()
                    streamPointer.pointee.dst_ptr = dstBase
                    streamPointer.pointee.dst_size = deflateChunkSize
                    let previousSrcSize = streamPointer.pointee.src_size

                    let status = compression_stream_process(streamPointer, finalizeFlag)
                    let produced = deflateChunkSize - streamPointer.pointee.dst_size

                    if produced > 0 {
                        let newSize = Int64(output.count) + Int64(produced)
                        guard newSize <= expectedSize else {
                            throw ArchiveInspectorError.corruptEntryData(entryPath)
                        }
                        output.append(dstBase, count: produced)
                    }

                    switch status {
                    case COMPRESSION_STATUS_OK:
                        if produced == 0 && streamPointer.pointee.src_size == previousSrcSize {
                            throw ArchiveInspectorError.corruptEntryData(entryPath)
                        }
                    case COMPRESSION_STATUS_END:
                        return
                    default:
                        throw ArchiveInspectorError.corruptEntryData(entryPath)
                    }
                }
            }
        }

        guard Int64(output.count) == expectedSize else {
            throw ArchiveInspectorError.corruptEntryData(entryPath)
        }
        return output
    }

    private static func deflateRaw(_ input: Data) throws -> Data {
        if input.isEmpty {
            return Data([0x03, 0x00])
        }

        let streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPointer.deallocate() }

        let initStatus = compression_stream_init(
            streamPointer,
            COMPRESSION_STREAM_ENCODE,
            COMPRESSION_ZLIB
        )
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw ArchiveInspectorError.corruptEntryData("deflate")
        }
        defer { compression_stream_destroy(streamPointer) }

        var output = Data()
        var chunkBuffer = [UInt8](repeating: 0, count: deflateChunkSize)
        let finalizeFlag = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)

        try input.withUnsafeBytes { rawInput in
            guard let sourceBase = rawInput.bindMemory(to: UInt8.self).baseAddress else {
                throw ArchiveInspectorError.corruptEntryData("deflate")
            }
            streamPointer.pointee.src_ptr = sourceBase
            streamPointer.pointee.src_size = input.count

            try chunkBuffer.withUnsafeMutableBufferPointer { dstBuffer in
                guard let dstBase = dstBuffer.baseAddress else {
                    throw ArchiveInspectorError.corruptEntryData("deflate")
                }

                while true {
                    streamPointer.pointee.dst_ptr = dstBase
                    streamPointer.pointee.dst_size = deflateChunkSize
                    let status = compression_stream_process(streamPointer, finalizeFlag)
                    let produced = deflateChunkSize - streamPointer.pointee.dst_size
                    if produced > 0 {
                        output.append(dstBase, count: produced)
                    }

                    switch status {
                    case COMPRESSION_STATUS_OK:
                        continue
                    case COMPRESSION_STATUS_END:
                        return
                    default:
                        throw ArchiveInspectorError.corruptEntryData("deflate")
                    }
                }
            }
        }

        return output
    }

    // MARK: - Path Safety & Atomic Collision-Free Writes

    private static func resolveDestination(
        for entry: ZipArchiveEntry,
        rootDirectory: URL,
        canonicalRoot: String,
        canonicalRootPrefix: String,
        flattenFolders: Bool
    ) throws -> (parent: URL, fileName: String) {
        guard isSafeRelativePath(entry.path) else {
            throw ArchiveInspectorError.unsafeEntryPath(entry.path)
        }

        let components = entry.path.split(separator: "/").map(String.init)
        guard let fileName = components.last,
            !fileName.isEmpty,
            fileName != ".",
            fileName != "..",
            !fileName.contains("/"),
            !fileName.contains("\\")
        else {
            throw ArchiveInspectorError.unsafeEntryPath(entry.path)
        }

        if flattenFolders || components.count == 1 {
            return (rootDirectory, fileName)
        }

        var parent = rootDirectory
        for folder in components.dropLast() {
            parent = parent.appending(path: folder, directoryHint: .isDirectory)
        }

        let resolvedParent = parent.standardizedFileURL.path
        guard resolvedParent == canonicalRoot || resolvedParent.hasPrefix(canonicalRootPrefix) else {
            throw ArchiveInspectorError.unsafeEntryPath(entry.path)
        }
        return (parent, fileName)
    }

    private static func writeAtomicallyCollisionFree(
        data: Data,
        baseFileName: String,
        into directory: URL
    ) throws -> URL {
        let partialURL = directory.appending(path: ".\(baseFileName).partial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partialURL) }
        try data.write(to: partialURL)

        let (stem, ext) = splitFileName(baseFileName)
        for attempt in 1...10_000 {
            let candidateName: String
            if attempt == 1 {
                candidateName = baseFileName
            } else if ext.isEmpty {
                candidateName = "\(stem)-\(attempt)"
            } else {
                candidateName = "\(stem)-\(attempt).\(ext)"
            }

            let candidateURL = directory.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            }
        }
        throw ArchiveInspectorError.corruptEntryData(baseFileName)
    }

    private static func splitFileName(_ name: String) -> (stem: String, ext: String) {
        guard let dotIndex = name.lastIndex(of: "."), dotIndex != name.startIndex else {
            return (name, "")
        }
        let stem = String(name[..<dotIndex])
        let afterDot = name.index(after: dotIndex)
        let ext = afterDot < name.endIndex ? String(name[afterDot...]) : ""
        return (stem, ext)
    }

    private static func normalizeEntryPath(_ rawPath: String) -> String {
        var result = rawPath
        while result.hasPrefix("./") && result.count > 2 {
            result.removeFirst(2)
        }
        return result
    }

    private static func extractFileName(from path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        if let slash = trimmed.lastIndex(of: "/") {
            let next = trimmed.index(after: slash)
            if next < trimmed.endIndex {
                return String(trimmed[next...])
            }
        }
        return trimmed
    }

    // MARK: - Binary Helpers

    private static func readExactBytes(
        from handle: FileHandle,
        offset: UInt64,
        count: Int
    ) throws -> Data {
        do {
            try handle.seek(toOffset: offset)
        } catch {
            throw ArchiveInspectorError.unreadableArchive
        }

        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            let remaining = count - result.count
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: remaining)
            } catch {
                throw ArchiveInspectorError.unreadableArchive
            }
            guard let chunk, !chunk.isEmpty else {
                throw ArchiveInspectorError.notAZipArchive
            }
            result.append(chunk)
        }
        return result
    }

    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        UInt64(readUInt32LE(bytes, at: offset))
            | (UInt64(readUInt32LE(bytes, at: offset + 4)) << 32)
    }

    private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
