import AVFoundation
import AppCore
import CoreGraphics
import Foundation
import ImageIO
import MediaEngine
import PDFKit
import UniformTypeIdentifiers

/// Controls which privacy-sensitive metadata groups are stripped into a verified copy.
public struct MetadataScrubOptions: Equatable, Codable, Sendable {
    public var stripLocation: Bool
    public var stripCameraAndDevice: Bool
    public var stripAuthorAndDocument: Bool
    public var stripDates: Bool

    public init(
        stripLocation: Bool = true,
        stripCameraAndDevice: Bool = true,
        stripAuthorAndDocument: Bool = true,
        stripDates: Bool = false
    ) {
        self.stripLocation = stripLocation
        self.stripCameraAndDevice = stripCameraAndDevice
        self.stripAuthorAndDocument = stripAuthorAndDocument
        self.stripDates = stripDates
    }

    public static let shareSafe = MetadataScrubOptions()
    public static let maximumPrivacy = MetadataScrubOptions(
        stripLocation: true, stripCameraAndDevice: true, stripAuthorAndDocument: true, stripDates: true)
}

/// Errors raised during metadata scrubbing or post-write verification.
public enum MetadataScrubError: LocalizedError, Sendable {
    case unsupportedFileType(String)
    case unreadableSource(String)
    case exportFailed(String)
    case verificationFailed(remainingKeys: [String])

    public var errorDescription: String? {
        switch self {
        case .unsupportedFileType(let name): "Unsupported file type for \(name)."
        case .unreadableSource(let name): "Could not read \(name)."
        case .exportFailed(let reason): "Could not save clean copy: \(reason)."
        case .verificationFailed(let keys):
            "Verification blocked saving because private tags remained: \(keys.joined(separator: ", "))."
        }
    }
}

/// Verified report returned after writing one cleaned copy.
public struct MetadataScrubResult: Sendable, Equatable {
    public let sourceURL: URL
    public let outputURL: URL
    public let beforeInventory: MetadataInventory
    public let afterInventory: MetadataInventory
    public let diff: MetadataReport
    public let originalBytes: Int64
    public let outputBytes: Int64

    public var removedItems: [MetadataItem] {
        diff.lost
    }

    public init(
        sourceURL: URL,
        outputURL: URL,
        beforeInventory: MetadataInventory,
        afterInventory: MetadataInventory,
        diff: MetadataReport,
        originalBytes: Int64,
        outputBytes: Int64
    ) {
        self.sourceURL = sourceURL
        self.outputURL = outputURL
        self.beforeInventory = beforeInventory
        self.afterInventory = afterInventory
        self.diff = diff
        self.originalBytes = originalBytes
        self.outputBytes = outputBytes
    }
}

/// Strips GPS, camera serials, author/creator info, and optional capture dates into new verified files without ever
/// altering originals.
public enum MetadataScrubber {
    /// Writes a scrubbed copy of `sourceURL` inside `destinationDirectory` (with `_clean` suffix and collision avoidance)
    /// and verifies that requested private keys no longer appear in the output.
    public static func scrub(
        sourceURL: URL,
        destinationDirectory: URL,
        options: MetadataScrubOptions = .shareSafe
    ) async throws -> MetadataScrubResult {
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let beforeInventory = try await MetadataInspectorService.inventory(of: sourceURL)
        let originalBytes = fileSize(of: sourceURL)

        let ext = sourceURL.pathExtension.isEmpty ? "dat" : sourceURL.pathExtension
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let finalURL = uniqueDestinationURL(directory: destinationDirectory, stem: "\(stem)_clean", ext: ext)
        let partialURL = destinationDirectory.appending(path: ".\(UUID().uuidString).partial.\(ext)")

        do {
            let kind = MetadataFileKind.detect(for: sourceURL)
            switch kind {
            case .image:
                try await Task.detached(priority: .userInitiated) {
                    try scrubImage(sourceURL: sourceURL, partialURL: partialURL, options: options)
                }.value
            case .video, .audio:
                try await scrubAVAsset(sourceURL: sourceURL, partialURL: partialURL, kind: kind, options: options)
            case .pdf:
                try await Task.detached(priority: .userInitiated) {
                    try scrubPDF(sourceURL: sourceURL, partialURL: partialURL, options: options)
                }.value
            case .other:
                throw MetadataScrubError.unsupportedFileType(sourceURL.lastPathComponent)
            }

            let afterInventory = try await MetadataInspectorService.inventory(of: partialURL)
            let leaked = remainingDisallowedKeys(in: afterInventory, options: options)
            guard leaked.isEmpty else {
                try? FileManager.default.removeItem(at: partialURL)
                throw MetadataScrubError.verificationFailed(remainingKeys: leaked)
            }

            try AtomicOutput.moveWithoutReplacing(partialURL, to: finalURL)
            let outputBytes = fileSize(of: finalURL)
            let diff = MetadataDiff.report(source: beforeInventory, output: afterInventory)

            return MetadataScrubResult(
                sourceURL: sourceURL,
                outputURL: finalURL,
                beforeInventory: beforeInventory,
                afterInventory: afterInventory,
                diff: diff,
                originalBytes: originalBytes,
                outputBytes: outputBytes)
        } catch {
            try? FileManager.default.removeItem(at: partialURL)
            throw error
        }
    }

    // MARK: - Verification Guard

    static func remainingDisallowedKeys(in inventory: MetadataInventory, options: MetadataScrubOptions) -> [String] {
        var leaked: [String] = []
        for item in inventory.items {
            if options.stripLocation, item.category == .location || item.key.lowercased().contains("location") {
                leaked.append(item.key)
            }
            if options.stripCameraAndDevice,
                [
                    "exif.BodySerialNumber", "exif.LensSerialNumber", "exif.CameraOwnerName",
                    "exif.UserComment", "makerApple.present", "tiff.Software", "tiff.Make", "tiff.Model",
                    "qt.com.apple.quicktime.make", "qt.com.apple.quicktime.model", "qt.com.apple.quicktime.software",
                ].contains(item.key) || item.key.hasPrefix("iptc.")
            {
                leaked.append(item.key)
            }
            if options.stripAuthorAndDocument,
                [
                    "pdf.author", "pdf.creator", "pdf.subject", "pdf.keywords", "tiff.Artist",
                    "tiff.Copyright", "qt.com.apple.quicktime.author",
                ].contains(item.key)
            {
                leaked.append(item.key)
            }
            if options.stripDates,
                [
                    "exif.DateTimeOriginal", "exif.DateTimeDigitized", "pdf.creationDate",
                    "qt.com.apple.quicktime.creationdate",
                ]
                .contains(item.key)
            {
                leaked.append(item.key)
            }
        }
        return leaked
    }

    // MARK: - Image Pipeline

    private static func scrubImage(sourceURL: URL, partialURL: URL, options: MetadataScrubOptions) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
            let type = CGImageSourceGetType(source)
        else { throw MetadataScrubError.unreadableSource(sourceURL.lastPathComponent) }

        let rawProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]

        // First try lossless transcoder copy (`CGImageDestinationAddImageFromSource`) stripping targeted dictionaries.
        let copySuccess = writeImageRemovingDictionaries(
            source: source, type: type, rawProps: rawProps, destinationURL: partialURL, options: options)

        if copySuccess,
            let check = try? MetadataInspectorService.imageInventorySync(of: partialURL),
            remainingDisallowedKeys(in: check, options: options).isEmpty
        {
            return
        }

        // Fallback: raster copy keeping only orientation and DPI when partial dictionary stripping couldn't drop all keys.
        try? FileManager.default.removeItem(at: partialURL)
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let destination = CGImageDestinationCreateWithURL(partialURL as CFURL, type, 1, nil)
        else { throw MetadataScrubError.exportFailed("Image encoder could not initialize.") }

        var cleanProps: [CFString: Any] = [:]
        for safeKey in [kCGImagePropertyOrientation, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            if let value = rawProps[safeKey] { cleanProps[safeKey] = value }
        }
        CGImageDestinationAddImage(destination, cgImage, cleanProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MetadataScrubError.exportFailed("Image encoder could not finalize output.")
        }
    }

    private static func writeImageRemovingDictionaries(
        source: CGImageSource,
        type: CFString,
        rawProps: [CFString: Any],
        destinationURL: URL,
        options: MetadataScrubOptions
    ) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, type, 1, nil) else {
            return false
        }

        var delta: [CFString: Any] = [:]
        if options.stripLocation {
            delta[kCGImagePropertyGPSDictionary] = kCFNull
            delta[kCGImageMetadataShouldExcludeGPS] = kCFBooleanTrue
        }
        if options.stripCameraAndDevice {
            delta[kCGImagePropertyMakerAppleDictionary] = kCFNull
            delta[kCGImagePropertyIPTCDictionary] = kCFNull
        }
        if options.stripCameraAndDevice || options.stripDates {
            if var exif = rawProps[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                if options.stripCameraAndDevice {
                    for key in [
                        kCGImagePropertyExifUserComment, kCGImagePropertyExifBodySerialNumber,
                        kCGImagePropertyExifLensSerialNumber, kCGImagePropertyExifCameraOwnerName,
                        kCGImagePropertyExifLensMake, kCGImagePropertyExifLensModel,
                    ] {
                        exif.removeValue(forKey: key)
                    }
                }
                if options.stripDates {
                    exif.removeValue(forKey: kCGImagePropertyExifDateTimeOriginal)
                    exif.removeValue(forKey: kCGImagePropertyExifDateTimeDigitized)
                }
                delta[kCGImagePropertyExifDictionary] = exif.isEmpty ? kCFNull : exif
            }
        }
        if options.stripCameraAndDevice || options.stripAuthorAndDocument || options.stripDates {
            if var tiff = rawProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                if options.stripCameraAndDevice {
                    for key in [
                        kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFSoftware,
                        kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright,
                    ] {
                        tiff.removeValue(forKey: key)
                    }
                } else if options.stripAuthorAndDocument {
                    tiff.removeValue(forKey: kCGImagePropertyTIFFArtist)
                    tiff.removeValue(forKey: kCGImagePropertyTIFFCopyright)
                }
                if options.stripDates {
                    tiff.removeValue(forKey: kCGImagePropertyTIFFDateTime)
                }
                delta[kCGImagePropertyTIFFDictionary] = tiff.isEmpty ? kCFNull : tiff
            }
        }

        CGImageDestinationAddImageFromSource(destination, source, 0, delta as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    // MARK: - Video / Audio Passthrough Pipeline

    private static func scrubAVAsset(
        sourceURL: URL, partialURL: URL, kind: MetadataFileKind, options: MetadataScrubOptions
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let ext = sourceURL.pathExtension.lowercased()
        let fileType: AVFileType =
            switch ext {
            case "mov": .mov
            case "m4v": .m4v
            case "m4a": .m4a
            case "mp3": .m4a
            default: kind == .audio ? .m4a : .mp4
            }

        let sourceMetadata = try await asset.load(.metadata)
        let keptMetadata = filteredAVMetadata(sourceMetadata, options: options)

        if [.mov, .mp4, .m4v, .m4a].contains(fileType) {
            try await rewriteAVTracksPassthrough(
                asset: asset, partialURL: partialURL, fileType: fileType, metadata: keptMetadata)
            return
        }

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw MetadataScrubError.exportFailed("Passthrough exporter is unavailable.")
        }
        session.metadataItemFilter = .forSharing()
        try await session.export(to: partialURL, as: fileType)
    }

    private static func rewriteAVTracksPassthrough(
        asset: AVAsset,
        partialURL: URL,
        fileType: AVFileType,
        metadata: [AVMetadataItem]
    ) async throws {
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: partialURL, fileType: fileType)
        writer.metadata = metadata

        let tracks = try await asset.load(.tracks)
        var pairs: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)] = []

        for track in tracks {
            let mediaType = track.mediaType
            guard mediaType == .video || mediaType == .audio else { continue }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { continue }

            let descriptions = try await track.load(.formatDescriptions)
            let input = AVAssetWriterInput(
                mediaType: mediaType, outputSettings: nil, sourceFormatHint: descriptions.first)
            input.expectsMediaDataInRealTime = false
            if mediaType == .video {
                input.transform = try await track.load(.preferredTransform)
            }
            guard writer.canAdd(input) else { continue }

            reader.add(output)
            writer.add(input)
            pairs.append((output, input))
        }

        guard !pairs.isEmpty else {
            throw MetadataScrubError.exportFailed("No readable media tracks found.")
        }

        guard reader.startReading() else {
            throw reader.error ?? MetadataScrubError.exportFailed("Could not start reading tracks.")
        }
        guard writer.startWriting() else {
            throw writer.error ?? MetadataScrubError.exportFailed("Could not start writing tracks.")
        }
        writer.startSession(atSourceTime: .zero)

        // Feed every track interleaved so AVAssetWriter never stalls waiting on another track's timestamps.
        var active = pairs
        while !active.isEmpty {
            try Task.checkCancellation()
            if reader.status == .failed {
                throw reader.error ?? MetadataScrubError.exportFailed("Track reader failed.")
            }
            if writer.status == .failed {
                throw writer.error ?? MetadataScrubError.exportFailed("Track writer failed.")
            }
            var didProgress = false
            var index = 0
            while index < active.count {
                let (output, input) = active[index]
                if input.isReadyForMoreMediaData {
                    if let sample = output.copyNextSampleBuffer() {
                        if !input.append(sample) {
                            throw writer.error ?? MetadataScrubError.exportFailed("Failed appending sample buffer.")
                        }
                        didProgress = true
                        index += 1
                    } else {
                        input.markAsFinished()
                        active.remove(at: index)
                        didProgress = true
                    }
                } else {
                    index += 1
                }
            }
            if !didProgress {
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        if reader.status == .failed {
            throw reader.error ?? MetadataScrubError.exportFailed("Track reader failed.")
        }

        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? MetadataScrubError.exportFailed("Writer did not complete.")
        }
    }

    private static func filteredAVMetadata(_ items: [AVMetadataItem], options: MetadataScrubOptions) -> [AVMetadataItem]
    {
        items.filter { item in
            let common = item.commonKey?.rawValue.lowercased() ?? ""
            let identifier = item.identifier?.rawValue.lowercased() ?? ""
            let combined = "\(common) \(identifier)"

            if options.stripLocation, combined.contains("location") || combined.contains("gps") {
                return false
            }
            if options.stripCameraAndDevice,
                combined.contains("make") || combined.contains("model") || combined.contains("software")
            {
                return false
            }
            if options.stripAuthorAndDocument,
                combined.contains("author") || combined.contains("artist") || combined.contains("creator")
            {
                return false
            }
            if options.stripDates, combined.contains("creationdate") {
                return false
            }
            return true
        }
    }

    // MARK: - PDF Pipeline

    private static func scrubPDF(sourceURL: URL, partialURL: URL, options: MetadataScrubOptions) throws {
        guard let document = PDFDocument(url: sourceURL) else {
            throw MetadataScrubError.unreadableSource(sourceURL.lastPathComponent)
        }
        var attrs = document.documentAttributes ?? [:]
        if options.stripAuthorAndDocument {
            attrs.removeValue(forKey: PDFDocumentAttribute.authorAttribute)
            attrs.removeValue(forKey: PDFDocumentAttribute.creatorAttribute)
            attrs.removeValue(forKey: PDFDocumentAttribute.subjectAttribute)
            attrs.removeValue(forKey: PDFDocumentAttribute.keywordsAttribute)
        }
        if options.stripCameraAndDevice {
            attrs.removeValue(forKey: PDFDocumentAttribute.producerAttribute)
        }
        if options.stripDates {
            attrs.removeValue(forKey: PDFDocumentAttribute.creationDateAttribute)
            attrs.removeValue(forKey: PDFDocumentAttribute.modificationDateAttribute)
        }
        document.documentAttributes = attrs
        guard document.write(to: partialURL) else {
            throw MetadataScrubError.exportFailed("PDF writer could not save clean document.")
        }
    }

    // MARK: - Helpers

    private static func fileSize(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private static func uniqueDestinationURL(directory: URL, stem: String, ext: String) -> URL {
        var attempt = directory.appending(path: "\(stem).\(ext)")
        var suffix = 2
        while FileManager.default.fileExists(atPath: attempt.path) {
            attempt = directory.appending(path: "\(stem)_\(suffix).\(ext)")
            suffix += 1
        }
        return attempt
    }
}
