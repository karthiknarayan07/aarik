import AppCore
import Foundation
import PhotosLibrary

public enum PhotosHygieneKind: String, CaseIterable, Identifiable, Sendable {
    case large4KVideo
    case heavyLivePhoto
    case rawPhoto

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .large4KVideo: "Large 4K Video"
        case .heavyLivePhoto: "Live Photo Video"
        case .rawPhoto: "RAW Photo"
        }
    }
}

public struct PhotosHygieneFinding: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: PhotosHygieneKind
    public let fileName: String
    public let totalBytes: Int64
    public let reclaimableHintBytes: Int64
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let duration: Double
    public let creationDate: Date?
}

public struct PhotosHygieneReport: Equatable, Sendable {
    public let totalAssetsScanned: Int
    public let totalLibraryBytes: Int64
    public let largeVideosCount: Int
    public let largeVideosBytes: Int64
    public let livePhotosCount: Int
    public let livePhotoPairedVideoBytes: Int64
    public let rawPhotosCount: Int
    public let rawPhotosBytes: Int64
    public let findings: [PhotosHygieneFinding]

    public var totalReclaimableHintBytes: Int64 {
        findings.reduce(0) { $0 + $1.reclaimableHintBytes }
    }
}

/// Audits the Photos library using metadata only (never downloads from iCloud) and moves user-confirmed items to
/// Recently Deleted via `PhotoStore.deleteAssets`.
public enum PhotosHygieneAuditor {
    public static let defaultLargeVideoMinBytes: Int64 = 40_000_000

    public static func audit(
        store: any PhotoStore,
        largeVideoMinBytes: Int64 = defaultLargeVideoMinBytes
    ) async throws -> PhotosHygieneReport {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) { () async throws -> PhotosHygieneReport in
            try Task.checkCancellation()
            let assets = try await store.mediaAssets()
            let missingDetails = assets.filter(\.needsResourceDetails).map(\.id)
            let detailsMap = missingDetails.isEmpty ? [:] : await store.resourceDetails(for: missingDetails)

            var totalBytes: Int64 = 0
            var largeVideosCount = 0
            var largeVideosBytes: Int64 = 0
            var livePhotosCount = 0
            var livePhotoPairedVideoBytes: Int64 = 0
            var rawPhotosCount = 0
            var rawPhotosBytes: Int64 = 0
            var findings: [PhotosHygieneFinding] = []

            for asset in assets {
                try Task.checkCancellation()
                let detail = detailsMap[asset.id]
                let fileName = detail?.originalFileName ?? asset.originalFileName
                let primarySize = detail?.originalByteSize ?? asset.originalByteSize ?? 0
                let pairedVideoSize = detail?.pairedVideoByteSize ?? asset.pairedVideoByteSize ?? 0
                let isRAW = detail?.isRAW ?? asset.subtypes.contains(.rawPhoto)
                let assetTotal = primarySize + pairedVideoSize
                totalBytes += assetTotal

                if asset.mediaKind == .video {
                    let shortSide = min(asset.pixelSize.width, asset.pixelSize.height)
                    if primarySize >= largeVideoMinBytes || shortSide >= 2160 {
                        largeVideosCount += 1
                        largeVideosBytes += primarySize
                        // Typical 4K -> 1080p or compressed estimate ~60% savings hint.
                        let hint = Int64(Double(primarySize) * 0.60)
                        findings.append(
                            PhotosHygieneFinding(
                                id: asset.id,
                                kind: .large4KVideo,
                                fileName: fileName.isEmpty ? "Video" : fileName,
                                totalBytes: primarySize,
                                reclaimableHintBytes: hint,
                                pixelWidth: Int(asset.pixelSize.width),
                                pixelHeight: Int(asset.pixelSize.height),
                                duration: asset.duration,
                                creationDate: asset.creationDate
                            ))
                    }
                } else if asset.isLivePhoto, pairedVideoSize > 0 {
                    livePhotosCount += 1
                    livePhotoPairedVideoBytes += pairedVideoSize
                    findings.append(
                        PhotosHygieneFinding(
                            id: asset.id,
                            kind: .heavyLivePhoto,
                            fileName: fileName.isEmpty ? "Live Photo" : fileName,
                            totalBytes: assetTotal,
                            reclaimableHintBytes: pairedVideoSize,
                            pixelWidth: Int(asset.pixelSize.width),
                            pixelHeight: Int(asset.pixelSize.height),
                            duration: 0,
                            creationDate: asset.creationDate
                        ))
                } else if isRAW {
                    rawPhotosCount += 1
                    rawPhotosBytes += primarySize
                    findings.append(
                        PhotosHygieneFinding(
                            id: asset.id,
                            kind: .rawPhoto,
                            fileName: fileName.isEmpty ? "RAW Photo" : fileName,
                            totalBytes: primarySize,
                            reclaimableHintBytes: Int64(Double(primarySize) * 0.70),
                            pixelWidth: Int(asset.pixelSize.width),
                            pixelHeight: Int(asset.pixelSize.height),
                            duration: 0,
                            creationDate: asset.creationDate
                        ))
                }
            }

            findings.sort { $0.reclaimableHintBytes > $1.reclaimableHintBytes }

            return PhotosHygieneReport(
                totalAssetsScanned: assets.count,
                totalLibraryBytes: totalBytes,
                largeVideosCount: largeVideosCount,
                largeVideosBytes: largeVideosBytes,
                livePhotosCount: livePhotosCount,
                livePhotoPairedVideoBytes: livePhotoPairedVideoBytes,
                rawPhotosCount: rawPhotosCount,
                rawPhotosBytes: rawPhotosBytes,
                findings: findings
            )
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    public static func deleteSelected(ids: [String], store: any PhotoStore) async throws {
        guard !ids.isEmpty else { return }
        try await store.deleteAssets(ids: ids)
    }
}
