import AppCore
import CryptoKit
import Darwin
import Foundation

enum PDFReplacementError: LocalizedError {
    case changedOriginal, changedOutput, unableToInstall

    var errorDescription: String? {
        switch self {
        case .changedOriginal: "The original changed after the copy was made. Make a new copy before replacing it."
        case .changedOutput: "The verified copy changed. Make a new copy before replacing the original."
        case .unableToInstall:
            "The copy could not be placed at the original location. Check Trash or Recently Deleted for the original."
        }
    }
}

struct PDFSourceIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: Int64
    let modificationSeconds: Int
    let modificationNanoseconds: Int
    let changeSeconds: Int
    let changeNanoseconds: Int

    init?(url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = Int64(info.st_size)
        modificationSeconds = info.st_mtimespec.tv_sec
        modificationNanoseconds = info.st_mtimespec.tv_nsec
        changeSeconds = info.st_ctimespec.tv_sec
        changeNanoseconds = info.st_ctimespec.tv_nsec
    }
}

enum PDFReplacement {
    typealias Digest = [UInt8]

    static func digest(_ url: URL) throws -> Digest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return Array(hash.finalize())
    }

    /// The trash seam permits tests to use an isolated folder instead of the real Trash.
    static func replace(
        original: URL, verifiedOutput: URL, sourceIdentity: PDFSourceIdentity, sourceDigest: Digest,
        outputDigest: Digest,
        trash: (URL) throws -> URL? = { url in
            var trashed: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
            return trashed as URL?
        },
        install: (URL, URL) -> Int32 = { renamex_np($0.path, $1.path, UInt32(RENAME_EXCL)) }
    ) throws {
        let access = original.startAccessingSecurityScopedResource()
        defer { if access { original.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var outcome: Result<Void, any Error>?
        NSFileCoordinator().coordinate(writingItemAt: original, options: .forReplacing, error: &coordinationError) {
            coordinated in
            outcome = Result {
                guard PDFSourceIdentity(url: coordinated) == sourceIdentity,
                    try digest(coordinated) == sourceDigest
                else { throw PDFReplacementError.changedOriginal }
                guard try digest(verifiedOutput) == outputDigest else { throw PDFReplacementError.changedOutput }
                let space = DiskSpaceCheck()
                let owner = UUID()
                defer { space.release(owner: owner) }
                let bytes = try verifiedOutput.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                try space.verify([SpaceNeed(url: coordinated, bytes: Int64(bytes))], reservingFor: owner)
                let partial = coordinated.deletingLastPathComponent().appending(
                    path: ".pdf-replacement-\(UUID().uuidString).partial")
                try FileManager.default.copyItem(at: verifiedOutput, to: partial)
                var statInfo = stat()
                guard lstat(partial.path, &statInfo) == 0 else { throw PDFReplacementError.unableToInstall }
                defer {
                    var current = stat()
                    if lstat(partial.path, &current) == 0, current.st_dev == statInfo.st_dev,
                        current.st_ino == statInfo.st_ino
                    {
                        try? FileManager.default.removeItem(at: partial)
                    }
                }
                guard try digest(partial) == outputDigest else { throw PDFReplacementError.changedOutput }
                guard PDFSourceIdentity(url: coordinated) == sourceIdentity,
                    try digest(coordinated) == sourceDigest
                else { throw PDFReplacementError.changedOriginal }
                try Task.checkCancellation()
                let trashed = try trash(coordinated)
                guard install(partial, coordinated) == 0 else {
                    if let trashed { _ = renamex_np(trashed.path, coordinated.path, UInt32(RENAME_EXCL)) }
                    throw PDFReplacementError.unableToInstall
                }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw PDFReplacementError.unableToInstall }
        try outcome.get()
    }
}
