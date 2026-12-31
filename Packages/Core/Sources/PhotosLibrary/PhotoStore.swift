import AppCore
import CoreGraphics
import Foundation

/// Where a video was taken.
public struct PhotoLocation: Sendable, Hashable {
    public let latitude: Double
    public let longitude: Double
    /// Meters above sea level; nil when unknown.
    public let altitude: Double?

    public init(latitude: Double, longitude: Double, altitude: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }
}

/// Media subtypes Photos records for an asset.
public struct PhotoSubtypes: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Slo-mo.
    public static let highFrameRate = PhotoSubtypes(rawValue: 1 << 0)
    public static let cinematic = PhotoSubtypes(rawValue: 1 << 1)
    /// Spatial video (two views).
    public static let spatial = PhotoSubtypes(rawValue: 1 << 2)
    public static let timelapse = PhotoSubtypes(rawValue: 1 << 3)
    public static let streamed = PhotoSubtypes(rawValue: 1 << 4)
    public static let livePhoto = PhotoSubtypes(rawValue: 1 << 5)
    public static let depthEffect = PhotoSubtypes(rawValue: 1 << 6)
    public static let hdrPhoto = PhotoSubtypes(rawValue: 1 << 7)
    public static let rawPhoto = PhotoSubtypes(rawValue: 1 << 8)
    public static let screenshot = PhotoSubtypes(rawValue: 1 << 9)
}

/// One video or image in the Photos library, read from its metadata only (nothing is downloaded).
public struct PhotoAsset: Sendable, Hashable, Identifiable {
    /// The Photos local identifier.
    public let id: String
    public let mediaKind: MediaKind
    public let creationDate: Date?
    public let location: PhotoLocation?
    /// Size as displayed.
    public let pixelSize: CGSize
    /// Seconds (0 for images).
    public let duration: Double
    public let isFavorite: Bool
    public let isHidden: Bool
    /// True when the asset was edited in Photos.
    public let hasAdjustments: Bool
    public let subtypes: PhotoSubtypes
    public let originalFileName: String
    /// Size of the primary original resource; nil when Photos doesn't say.
    public let originalByteSize: Int64?
    /// Size of a Live Photo's paired `.mov` resource; nil for still images/videos or when unknown.
    public let pairedVideoByteSize: Int64?
    /// Whether the original is on this device (false when only in iCloud); nil when Photos doesn't say.
    public let isLocallyAvailable: Bool?
    /// When the asset last changed in Photos (an edit changes it); nil when Photos doesn't say.
    public let modificationDate: Date?
    /// The caption (description) the person wrote in Photos. Read for a single asset (`PhotoStore.asset(id:)`) and
    /// only where the OS offers it (version 27); nil in listings and when there is none.
    public let caption: String?

    public var isLivePhoto: Bool { mediaKind == .image && subtypes.contains(.livePhoto) }

    public init(
        id: String, mediaKind: MediaKind = .video, creationDate: Date? = nil, location: PhotoLocation? = nil,
        pixelSize: CGSize, duration: Double = 0, isFavorite: Bool = false, isHidden: Bool = false,
        hasAdjustments: Bool = false, subtypes: PhotoSubtypes = [], originalFileName: String,
        originalByteSize: Int64? = nil, pairedVideoByteSize: Int64? = nil, isLocallyAvailable: Bool? = nil,
        modificationDate: Date? = nil, caption: String? = nil
    ) {
        self.id = id
        self.mediaKind = mediaKind
        self.creationDate = creationDate
        self.location = location
        self.pixelSize = pixelSize
        self.duration = duration
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.hasAdjustments = hasAdjustments
        self.subtypes = subtypes
        self.originalFileName = originalFileName
        self.originalByteSize = originalByteSize
        self.pairedVideoByteSize = pairedVideoByteSize
        self.isLocallyAvailable = isLocallyAvailable
        self.modificationDate = modificationDate
        self.caption = caption
    }

    /// The same asset with a caption.
    func withCaption(_ caption: String) -> PhotoAsset {
        PhotoAsset(
            id: id, mediaKind: mediaKind, creationDate: creationDate, location: location, pixelSize: pixelSize,
            duration: duration, isFavorite: isFavorite, isHidden: isHidden, hasAdjustments: hasAdjustments,
            subtypes: subtypes, originalFileName: originalFileName, originalByteSize: originalByteSize,
            pairedVideoByteSize: pairedVideoByteSize, isLocallyAvailable: isLocallyAvailable,
            modificationDate: modificationDate, caption: caption)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(mediaKind)
        hasher.combine(pixelSize.width)
        hasher.combine(pixelSize.height)
        hasher.combine(duration)
        hasher.combine(originalByteSize)
    }
}

/// The user's answer to the Photos access request.
public enum PhotoAuthorization: Sendable, Hashable {
    case notDetermined
    case denied
    case restricted
    /// Access to the photos the user picked only.
    case limited
    case authorized

    /// True when the library (or the picked part of it) can be read.
    public var allowsReading: Bool { self == .authorized || self == .limited }
}

public enum PhotoStoreError: Error, Sendable, Equatable, LocalizedError {
    case notAuthorized
    /// The asset with this local identifier is gone.
    case notInLibrary(String)
    /// The video had to come from iCloud and could not (offline, refused, or the download failed). The text is
    /// what PhotoKit said.
    case downloadFailed(String)
    /// Photos has no video to give for the asset, or the export failed; the text says why.
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .notAuthorized: "Access to your Photos library isn't allowed."
        case .notInLibrary: "No longer in your Photos library"
        case .downloadFailed: "Couldn't download from iCloud. Check that you're online and try again."
        case .unavailable(let reason): "Photos couldn't provide this video: \(reason)"
        }
    }
}

/// Where a Photos input fetch is. Downloading from iCloud is its own phase: it is usually the longest part (a
/// clip is fetched at network speed and exported in a fraction of a second), so it gets its own progress rather
/// than a slice of the job's.
public enum FetchProgress: Sendable, Equatable {
    /// Bringing the video from iCloud (or, when it is on this Mac, copying it out), 0 to 1.
    case downloading(Double)
    /// Rendering an edited video's current version into the work folder, 0 to 1.
    case exporting(Double)

    public var fraction: Double {
        switch self {
        case .downloading(let value), .exporting(let value): value
        }
    }
}

/// What a new Photos asset is created with: the file plus the fields copied from the source asset.
public struct PhotoSaveRequest: Sendable, Equatable {
    public let file: URL
    public let mediaKind: MediaKind
    /// Optional paired `.mov` when saving a preserved Live Photo.
    public let pairedVideoFile: URL?
    public let creationDate: Date?
    public let location: PhotoLocation?
    public let isFavorite: Bool
    public let isHidden: Bool
    /// The source's caption; nil or empty sets none.
    public let caption: String?
    /// Local identifiers of the albums to add the new asset to. An album that no longer exists is skipped.
    public let albums: [String]

    public init(
        file: URL, mediaKind: MediaKind = .video, pairedVideoFile: URL? = nil, creationDate: Date?,
        location: PhotoLocation?, isFavorite: Bool, isHidden: Bool, caption: String? = nil, albums: [String]
    ) {
        self.file = file
        self.mediaKind = mediaKind
        self.pairedVideoFile = pairedVideoFile
        self.creationDate = creationDate
        self.location = location
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.caption = caption
        self.albums = albums
    }

    /// The albums the new asset is added to: those requested that are in `existing`, in the requested order,
    /// each once.
    public func albumsToAdd(existing: Set<String>) -> [String] {
        var seen: Set<String> = []
        return albums.filter { existing.contains($0) && seen.insert($0).inserted }
    }
}

/// Access to the Photos library. The real one wraps PhotoKit; tests use `FakePhotoStore`.
public protocol PhotoStore: Sendable {
    func authorization() async -> PhotoAuthorization
    /// Asks for read and write access, showing the system prompt the first time.
    func requestAuthorization() async -> PhotoAuthorization
    /// Every video in the library, newest first. Never downloads from iCloud.
    func videos() async throws -> [PhotoAsset]
    /// Every video and image in the library, newest first. Never downloads from iCloud.
    func mediaAssets() async throws -> [PhotoAsset]
    /// Yields when the library changed; callers refetch (diffing is the caller's job).
    func changes() -> AsyncStream<Void>
    /// Local identifiers of the user albums that contain the asset.
    func albums(containing id: String) async throws -> [String]
    /// A thumbnail from what is on this Mac, or nil. Never downloads from iCloud.
    func thumbnail(for id: String, size: CGSize) async -> CGImage?
    /// The same thumbnail as a stream: the quick low-quality image as soon as Photos has one, then the final one,
    /// then it ends (at once when there is nothing). Cancelling the consumer cancels the request. Never downloads.
    func thumbnails(for id: String, size: CGSize) -> AsyncStream<CGImage>
    /// Reads the fields only an asset's resources know (file name and size, paired video, RAW) for `ids`. A listing
    /// leaves them out (`PhotoAsset.needsResourceDetails`) so it returns at once; the caller asks for them in the
    /// background, visible assets first. Ids it can't read are left out of the answer.
    func resourceDetails(for ids: [String]) async -> [String: PhotoResourceDetails]
    /// Tells the store which thumbnails will be asked for soon, so it can have them ready. Each call replaces the
    /// previous set.
    func prefetchThumbnails(_ targets: [ThumbnailTarget])
    /// The asset's current metadata (including whether it was edited); throws `notInLibrary` when it is gone.
    func asset(id: String) async throws -> PhotoAsset
    /// Adds a new video asset made from `request.file` in one change (the file is copied, never moved).
    func saveVideo(_ request: PhotoSaveRequest) async throws -> String
    /// Adds a new image (or Live Photo, when `request.pairedVideoFile` is non-nil) asset in one change.
    func saveImage(_ request: PhotoSaveRequest) async throws -> String
    /// Deletes assets the app can access (full or limited access). Photos always asks the user to confirm; throws
    /// `CancellationError` when the user declines.
    func deleteAssets(ids: [String]) async throws
    /// Writes the asset's original resource to `url`, downloading from iCloud when needed and reporting
    /// `.downloading` progress. Cancelling the task stops the transfer.
    func writeOriginal(id: String, to url: URL, progress: @escaping @Sendable (FetchProgress) -> Void) async throws
    /// Writes the current (edited) version to `url`, downloading from iCloud when needed.
    func exportCurrentVersion(
        id: String, to url: URL, progress: @escaping @Sendable (FetchProgress) -> Void
    ) async throws
    /// Writes a Live Photo's paired `.mov` resource to `url` (fullSizePairedVideo if `isEdited`, else pairedVideo).
    func writePairedVideo(
        id: String, to url: URL, isEdited: Bool, progress: @escaping @Sendable (FetchProgress) -> Void
    ) async throws
}

extension PhotoStore {
    public func thumbnails(for id: String, size: CGSize) -> AsyncStream<CGImage> {
        AsyncStream { continuation in
            let task = Task {
                if let image = await thumbnail(for: id, size: size) { continuation.yield(image) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func resourceDetails(for ids: [String]) async -> [String: PhotoResourceDetails] { [:] }

    public func prefetchThumbnails(_ targets: [ThumbnailTarget]) {}

    public func mediaAssets() async throws -> [PhotoAsset] {
        try await videos()
    }

    public func saveImage(_ request: PhotoSaveRequest) async throws -> String {
        try await saveVideo(request)
    }

    public func writePairedVideo(
        id: String, to url: URL, isEdited: Bool, progress: @escaping @Sendable (FetchProgress) -> Void
    ) async throws {
        throw PhotoStoreError.unavailable("it has no Live Photo video resource")
    }
}

extension PhotoStoreError: OutcomeCoded {
    public var outcomeCode: OutcomeCode {
        switch self {
        case .notAuthorized: .photosAccessDenied
        case .notInLibrary: .originalUnavailable
        case .downloadFailed: .iCloudDownloadFailed
        case .unavailable: .originalUnavailable
        }
    }
}
