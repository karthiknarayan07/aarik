import AppCore
import AppKit
import Foundation
import Observation

/// Inspects app-private data and temporary tool cache usage on disk, and safely clears idle temp caches.
@MainActor
@Observable
final class AppStorageInspector {
    private(set) var appDataBytes: Int64 = 0
    private(set) var tempCacheBytes: Int64 = 0
    private(set) var isScanning = false
    private(set) var lastClearedMessage: String?

    var totalBytes: Int64 {
        let (sum, overflow) = appDataBytes.addingReportingOverflow(tempCacheBytes)
        return overflow ? Int64.max : sum
    }

    let appDataURL: URL

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var isClearing = false

    private nonisolated static let tempSubdirectoryNames = [
        "metadata-tool",
        "filelab-tool",
        "pdf-tool",
        "audio-tool",
        "cleaner-tool",
    ]

    init(appDataURL: URL) {
        self.appDataURL = appDataURL
    }

    isolated deinit {
        scanTask?.cancel()
    }

    /// Scans `appDataURL` and known temporary tool cache folders off the main actor.
    func refresh() {
        guard !isClearing else { return }
        scanTask?.cancel()
        isScanning = true
        let dataURL = appDataURL

        scanTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { () -> StorageScanResult in
                Self.scanSizes(appDataURL: dataURL)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.appDataBytes = result.appDataBytes
            self.tempCacheBytes = result.tempCacheBytes
            self.isScanning = false
        }
    }

    /// Removes known tool temporary cache subdirectories when no work is active, then refreshes sizes.
    func clearTemporaryCaches(relaunchGate: RelaunchGate) {
        guard !relaunchGate.isBusy else {
            lastClearedMessage = "Wait for active work to finish before clearing temporary caches."
            return
        }
        guard !isClearing else { return }

        isClearing = true
        isScanning = true
        lastClearedMessage = nil
        scanTask?.cancel()

        let dataURL = appDataURL
        let workToken = relaunchGate.beginIndependentWork()

        scanTask = Task { [weak self, relaunchGate] in
            defer { relaunchGate.endIndependentWork(workToken) }
            let outcome = await Task.detached(priority: .userInitiated) { () -> TempCacheClearOutcome in
                Self.removeKnownTempSubdirectories(appDataURL: dataURL)
            }.value
            guard let self else { return }
            self.appDataBytes = outcome.scan.appDataBytes
            self.tempCacheBytes = outcome.scan.tempCacheBytes
            self.isScanning = false
            self.isClearing = false

            if outcome.clearedBytes > 0 {
                let formatted = ByteCountFormatter.string(
                    fromByteCount: outcome.clearedBytes,
                    countStyle: .file
                )
                self.lastClearedMessage = "Cleared \(formatted) of temporary caches."
            } else if outcome.removedAny {
                self.lastClearedMessage = "Cleared temporary caches."
            } else {
                self.lastClearedMessage = "Temporary caches are already empty."
            }
        }
    }

    /// Ensures `appDataURL` exists with owner-only permissions and reveals it in Finder.
    func revealAppDataFolder() {
        try? PrivateFileStore.createDirectory(at: appDataURL, container: appDataURL)
        NSWorkspace.shared.activateFileViewerSelecting([appDataURL])
    }

    private nonisolated static func scanSizes(appDataURL: URL) -> StorageScanResult {
        let fileManager = FileManager.default
        let appData = PrivateFileStore.directoryByteSize(at: appDataURL, fileManager: fileManager)
        let tempRoot = URL.temporaryDirectory.standardizedFileURL

        var tempTotal: Int64 = 0
        for name in tempSubdirectoryNames {
            let subdir = tempRoot.appending(path: name, directoryHint: .isDirectory)
            let size = PrivateFileStore.directoryByteSize(at: subdir, fileManager: fileManager)
            let (sum, overflow) = tempTotal.addingReportingOverflow(size)
            tempTotal = overflow ? Int64.max : sum
        }
        return StorageScanResult(appDataBytes: appData, tempCacheBytes: tempTotal)
    }

    private nonisolated static func removeKnownTempSubdirectories(
        appDataURL: URL
    ) -> TempCacheClearOutcome {
        let fileManager = FileManager.default
        let tempRoot = URL.temporaryDirectory.standardizedFileURL

        var clearedBytes: Int64 = 0
        var removedAny = false

        for name in tempSubdirectoryNames {
            let subdir = tempRoot.appending(path: name, directoryHint: .isDirectory).standardizedFileURL
            guard subdir.deletingLastPathComponent() == tempRoot else { continue }
            guard
                let values = try? subdir.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
                values.isSymbolicLink != true,
                values.isDirectory == true
            else {
                continue
            }

            let beforeBytes = PrivateFileStore.directoryByteSize(at: subdir, fileManager: fileManager)
            do {
                try fileManager.removeItem(at: subdir)
                removedAny = true
                let (sum, overflow) = clearedBytes.addingReportingOverflow(beforeBytes)
                clearedBytes = overflow ? Int64.max : sum
            } catch {
                continue
            }
        }

        let scan = scanSizes(appDataURL: appDataURL)
        return TempCacheClearOutcome(scan: scan, clearedBytes: clearedBytes, removedAny: removedAny)
    }
}

private struct StorageScanResult: Sendable {
    let appDataBytes: Int64
    let tempCacheBytes: Int64
}

private struct TempCacheClearOutcome: Sendable {
    let scan: StorageScanResult
    let clearedBytes: Int64
    let removedAny: Bool
}
