import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers
import Vision

#if os(macOS)
    import AppKit
#endif

/// Image container format read from or written to the system clipboard.
public enum ClipboardImageFormat: String, CaseIterable, Codable, Sendable {
    case png
    case tiff
    case jpeg
    case heic

    public var utType: UTType {
        switch self {
        case .png: .png
        case .tiff: .tiff
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    public var displayName: String {
        switch self {
        case .png: "PNG"
        case .tiff: "TIFF"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        }
    }
}

/// How Clipboard Guard re-encodes bloated clipboard screenshots and copied images.
public enum ClipboardCompressionMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case balanced
    case lossless

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .balanced: "Smart Size (PNG / JPEG)"
        case .lossless: "Lossless PNG Only"
        }
    }

    public var summary: String {
        switch self {
        case .balanced: "Keeps transparency as PNG and compacts large opaque images as high-quality JPEG."
        case .lossless: "Re-encodes to compressed PNG without lossy changes."
        }
    }
}

/// Persisted settings keys for Menu Bar Clipboard Guard.
public enum ClipboardGuardSettings {
    public static let enabledKey = "clipboardGuard.autoOptimize"
    public static let stripMetadataKey = "clipboardGuard.stripMetadata"
    public static let modeKey = "clipboardGuard.mode"
    public static let defaultLossyQuality = 0.88
}

/// Raw image data captured from a clipboard slot.
public struct ClipboardImagePayload: Equatable, Sendable {
    public let data: Data
    public let format: ClipboardImageFormat

    public init(data: Data, format: ClipboardImageFormat) {
        self.data = data
        self.format = format
    }
}

/// Outcome produced by attempting to shrink a clipboard image payload.
public enum ClipboardOptimizationOutcome: Equatable, Sendable {
    case optimized(payload: ClipboardImagePayload, originalBytes: Int64)
    case alreadyOptimal(originalBytes: Int64)
    case unsupported
}

/// Summary of the most recent successful clipboard optimization.
public struct ClipboardOptimizationRecord: Equatable, Sendable {
    public let originalBytes: Int64
    public let optimizedBytes: Int64
    public let outputFormat: ClipboardImageFormat
    public let strippedMetadata: Bool
    public let wasAutomatic: Bool
    public let date: Date

    public init(
        originalBytes: Int64,
        optimizedBytes: Int64,
        outputFormat: ClipboardImageFormat,
        strippedMetadata: Bool,
        wasAutomatic: Bool,
        date: Date = Date()
    ) {
        self.originalBytes = originalBytes
        self.optimizedBytes = optimizedBytes
        self.outputFormat = outputFormat
        self.strippedMetadata = strippedMetadata
        self.wasAutomatic = wasAutomatic
        self.date = date
    }

    public var savedBytes: Int64 {
        max(0, originalBytes - optimizedBytes)
    }

    public var savedPercent: Int {
        guard originalBytes > 0 else { return 0 }
        return Int((Double(savedBytes) / Double(originalBytes) * 100.0).rounded())
    }

    public var summaryText: String {
        let original = ByteCountFormatter.string(fromByteCount: originalBytes, countStyle: .file)
        let compact = ByteCountFormatter.string(fromByteCount: optimizedBytes, countStyle: .file)
        return "\(original) → \(compact) (-\(savedPercent)%)"
    }
}

/// Testable seam around the system pasteboard so unit tests never touch `NSPasteboard.general`.
@MainActor
public protocol ClipboardPasteboardProviding: AnyObject {
    var changeCount: Int { get }
    func readImage() -> ClipboardImagePayload?
    func writeImage(_ payload: ClipboardImagePayload)
    func writeText(_ string: String)
}

#if os(macOS)
    /// Live macOS pasteboard adapter backed by `NSPasteboard.general`.
    @MainActor
    public final class SystemClipboardPasteboard: ClipboardPasteboardProviding {
        private let pasteboard: NSPasteboard

        public init(pasteboard: NSPasteboard = .general) {
            self.pasteboard = pasteboard
        }

        public var changeCount: Int { pasteboard.changeCount }

        public func readImage() -> ClipboardImagePayload? {
            if pasteboard.types?.contains(.fileURL) == true {
                return nil
            }
            if let png = pasteboard.data(forType: .png), !png.isEmpty {
                return ClipboardImagePayload(data: png, format: .png)
            }
            if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty {
                return ClipboardImagePayload(data: tiff, format: .tiff)
            }
            let jpegType = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
            if let jpeg = pasteboard.data(forType: jpegType), !jpeg.isEmpty {
                return ClipboardImagePayload(data: jpeg, format: .jpeg)
            }
            let heicType = NSPasteboard.PasteboardType(UTType.heic.identifier)
            if let heic = pasteboard.data(forType: heicType), !heic.isEmpty {
                return ClipboardImagePayload(data: heic, format: .heic)
            }
            return nil
        }

        public func writeImage(_ payload: ClipboardImagePayload) {
            pasteboard.clearContents()
            let type: NSPasteboard.PasteboardType =
                switch payload.format {
                case .png: .png
                case .tiff: .tiff
                case .jpeg: NSPasteboard.PasteboardType(UTType.jpeg.identifier)
                case .heic: NSPasteboard.PasteboardType(UTType.heic.identifier)
                }
            pasteboard.setData(payload.data, forType: type)
        }

        public func writeText(_ string: String) {
            pasteboard.clearContents()
            pasteboard.setString(string, forType: .string)
        }
    }
#endif

/// Re-encodes bloated clipboard images offline via ImageIO, optionally strips identifying metadata, and refuses to
/// replace when output would not be strictly smaller.
public enum ClipboardImageOptimizer {
    /// Minimum bytes saved or output strictly smaller rule. Returns `.alreadyOptimal` if not smaller.
    public static func optimize(
        _ payload: ClipboardImagePayload,
        mode: ClipboardCompressionMode,
        stripMetadata: Bool,
        lossyQuality: Double = ClipboardGuardSettings.defaultLossyQuality
    ) async -> ClipboardOptimizationOutcome {
        await Task.detached(priority: .userInitiated) {
            optimizeSync(payload, mode: mode, stripMetadata: stripMetadata, lossyQuality: lossyQuality)
        }.value
    }

    private static func optimizeSync(
        _ payload: ClipboardImagePayload,
        mode: ClipboardCompressionMode,
        stripMetadata: Bool,
        lossyQuality: Double
    ) -> ClipboardOptimizationOutcome {
        let originalBytes = Int64(payload.data.count)
        guard originalBytes > 0,
            let source = CGImageSourceCreateWithData(payload.data as CFData, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return .unsupported }

        let properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let hasAlpha = imageHasAlpha(cgImage: cgImage, properties: properties)

        var candidates: [ClipboardImagePayload] = []

        if let pngData = encode(
            image: cgImage, format: .png, sourceProperties: properties, stripMetadata: stripMetadata,
            quality: nil)
        {
            candidates.append(ClipboardImagePayload(data: pngData, format: .png))
        }

        if mode == .balanced, !hasAlpha {
            if let jpegData = encode(
                image: cgImage, format: .jpeg, sourceProperties: properties, stripMetadata: stripMetadata,
                quality: lossyQuality)
            {
                candidates.append(ClipboardImagePayload(data: jpegData, format: .jpeg))
            }
        }

        guard let smallest = candidates.min(by: { $0.data.count < $1.data.count }) else {
            return .unsupported
        }

        let newBytes = Int64(smallest.data.count)
        guard newBytes < originalBytes else {
            // Even when bytes aren't reduced, if metadata stripping was requested on an image containing GPS/Exif,
            // only replace if requested AND re-encoded size is smaller or equal?
            // Keep invariant strict: only replace clipboard when strictly smaller unless metadata was removed.
            if stripMetadata, containsIdentifyingMetadata(properties), newBytes <= originalBytes {
                return .optimized(payload: smallest, originalBytes: originalBytes)
            }
            return .alreadyOptimal(originalBytes: originalBytes)
        }

        return .optimized(payload: smallest, originalBytes: originalBytes)
    }

    private static func imageHasAlpha(cgImage: CGImage, properties: [CFString: Any]) -> Bool {
        if let propAlpha = properties[kCGImagePropertyHasAlpha] as? Bool, !propAlpha {
            return false
        }
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            // Scan alpha channel quickly if declared pre-multiplied/last; screenshots from macOS often have
            // opaque alpha.
            return alphaChannelHasTransparency(cgImage)
        }
    }

    private static func alphaChannelHasTransparency(_ image: CGImage) -> Bool {
        guard let provider = image.dataProvider,
            let cfData = provider.data
        else { return true }
        let width = image.width
        let height = image.height
        let bpp = image.bitsPerPixel / 8
        guard bpp == 4, width > 0, height > 0 else { return true }
        let bytesPerRow = image.bytesPerRow
        guard let ptr = CFDataGetBytePtr(cfData) else { return true }
        let isLittleEndian32 = image.bitmapInfo.contains(.byteOrder32Little)
        let alphaOffset: Int
        switch image.alphaInfo {
        case .first, .premultipliedFirst: alphaOffset = isLittleEndian32 ? 3 : 0
        case .last, .premultipliedLast: alphaOffset = isLittleEndian32 ? 0 : 3
        default: return true
        }
        let stepY = max(1, height / 64)
        let stepX = max(1, width / 64)
        var y = 0
        while y < height {
            let row = y * bytesPerRow
            var x = 0
            while x < width {
                let offset = row + x * bpp + alphaOffset
                if offset < CFDataGetLength(cfData), ptr[offset] < 254 {
                    return true
                }
                x += stepX
            }
            y += stepY
        }
        return false
    }

    private static func containsIdentifyingMetadata(_ properties: [CFString: Any]) -> Bool {
        properties[kCGImagePropertyGPSDictionary] != nil
            || properties[kCGImagePropertyExifDictionary] != nil
            || properties[kCGImagePropertyIPTCDictionary] != nil
            || properties[kCGImagePropertyMakerAppleDictionary] != nil
    }

    private static func encode(
        image: CGImage,
        format: ClipboardImageFormat,
        sourceProperties: [CFString: Any],
        stripMetadata: Bool,
        quality: Double?
    ) -> Data? {
        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output, format.utType.identifier as CFString, 1, nil)
        else { return nil }

        var options: [CFString: Any] = [:]
        if stripMetadata {
            for safeKey in [
                kCGImagePropertyOrientation, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight,
            ] {
                if let value = sourceProperties[safeKey] { options[safeKey] = value }
            }
        } else {
            options = sourceProperties
        }

        if let quality, format == .jpeg || format == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }

        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// Runs on-device Vision text recognition on an image payload copied to the clipboard.
public enum ClipboardImageOCR {
    public static func recognizeText(in payload: ClipboardImagePayload) async -> String? {
        await Task.detached(priority: .userInitiated) {
            recognizeSync(payload)
        }.value
    }

    private static func recognizeSync(_ payload: ClipboardImagePayload) -> String? {
        guard let source = CGImageSourceCreateWithData(payload.data as CFData, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        let lines = (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: "\n")
    }
}

/// Coordinates opt-in automatic clipboard image shrinking, 1-click optimization, undo restoration, and OCR extraction.
@MainActor
@Observable
public final class ClipboardGuard {
    @ObservationIgnored private let pasteboard: any ClipboardPasteboardProviding
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let optimizer:
        @Sendable (ClipboardImagePayload, ClipboardCompressionMode, Bool) async -> ClipboardOptimizationOutcome
    @ObservationIgnored private let ocrRunner: @Sendable (ClipboardImagePayload) async -> String?

    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var lastObservedChangeCount: Int
    @ObservationIgnored private var lastWrittenChangeCount: Int?
    @ObservationIgnored private var lastOriginalPayload: ClipboardImagePayload?
    @ObservationIgnored private var lastOptimizedPayload: ClipboardImagePayload?

    public var isAutoOptimizeEnabled: Bool {
        didSet {
            defaults.set(isAutoOptimizeEnabled, forKey: ClipboardGuardSettings.enabledKey)
            if isAutoOptimizeEnabled {
                lastObservedChangeCount = pasteboard.changeCount
                startWatchLoop()
            } else {
                stopWatchLoop()
            }
        }
    }

    public var stripMetadata: Bool {
        didSet { defaults.set(stripMetadata, forKey: ClipboardGuardSettings.stripMetadataKey) }
    }

    public var mode: ClipboardCompressionMode {
        didSet { defaults.set(mode.rawValue, forKey: ClipboardGuardSettings.modeKey) }
    }

    public private(set) var isWorking = false
    public private(set) var lastRecord: ClipboardOptimizationRecord?
    public private(set) var statusMessage: String?
    public private(set) var sessionSavedBytes: Int64 = 0

    public var canRestoreOriginal: Bool { lastOriginalPayload != nil }

    public init(
        pasteboard: any ClipboardPasteboardProviding,
        defaults: UserDefaults = .standard,
        optimizer:
            @escaping @Sendable (ClipboardImagePayload, ClipboardCompressionMode, Bool) async ->
            ClipboardOptimizationOutcome = { payload, mode, stripMetadata in
                await ClipboardImageOptimizer.optimize(payload, mode: mode, stripMetadata: stripMetadata)
            },
        ocrRunner: @escaping @Sendable (ClipboardImagePayload) async -> String? = { payload in
            await ClipboardImageOCR.recognizeText(in: payload)
        }
    ) {
        self.pasteboard = pasteboard
        self.defaults = defaults
        self.optimizer = optimizer
        self.ocrRunner = ocrRunner
        self.lastObservedChangeCount = pasteboard.changeCount
        self.isAutoOptimizeEnabled = defaults.bool(forKey: ClipboardGuardSettings.enabledKey)
        self.stripMetadata =
            defaults.object(forKey: ClipboardGuardSettings.stripMetadataKey) as? Bool ?? true
        self.mode =
            defaults.string(forKey: ClipboardGuardSettings.modeKey)
            .flatMap(ClipboardCompressionMode.init(rawValue:)) ?? .balanced
    }

    /// Starts background monitoring if auto-optimization is enabled in settings.
    public func start() {
        lastObservedChangeCount = pasteboard.changeCount
        if isAutoOptimizeEnabled {
            startWatchLoop()
        }
    }

    /// Stops background monitoring cleanly.
    public func stop() {
        stopWatchLoop()
    }

    /// Evaluates one pasteboard tick; intended for both the watch loop and deterministic unit tests.
    @discardableResult
    public func pollOnce() async -> Bool {
        guard isAutoOptimizeEnabled, !isWorking else { return false }
        let currentCount = pasteboard.changeCount
        guard currentCount != lastObservedChangeCount else { return false }
        lastObservedChangeCount = currentCount
        if currentCount == lastWrittenChangeCount { return false }
        return await optimizeCurrentClipboard(automatic: true)
    }

    /// Optimizes whichever image is currently on the pasteboard.
    @discardableResult
    public func optimizeCurrentClipboard(automatic: Bool = false) async -> Bool {
        guard !isWorking else { return false }
        let initialChangeCount = pasteboard.changeCount
        guard let payload = pasteboard.readImage() else {
            if !automatic { statusMessage = "Copy an image or screenshot first." }
            return false
        }
        // Never re-process an image payload we just placed onto the pasteboard.
        if payload == lastOptimizedPayload {
            if !automatic { statusMessage = "Clipboard image is already optimized." }
            return false
        }

        isWorking = true
        defer { isWorking = false }

        let currentMode = mode
        let shouldStrip = stripMetadata
        let outcome = await optimizer(payload, currentMode, shouldStrip)

        // Do not overwrite if the user copied something else while we were optimizing.
        guard pasteboard.changeCount == initialChangeCount else {
            if !automatic { statusMessage = "Clipboard changed; kept your latest copy." }
            return false
        }

        switch outcome {
        case .optimized(let compact, let originalBytes):
            lastOriginalPayload = payload
            lastOptimizedPayload = compact
            pasteboard.writeImage(compact)
            let updatedCount = pasteboard.changeCount
            lastObservedChangeCount = updatedCount
            lastWrittenChangeCount = updatedCount

            let record = ClipboardOptimizationRecord(
                originalBytes: originalBytes,
                optimizedBytes: Int64(compact.data.count),
                outputFormat: compact.format,
                strippedMetadata: shouldStrip,
                wasAutomatic: automatic)
            lastRecord = record
            sessionSavedBytes += record.savedBytes
            statusMessage = "Clipboard image \(record.summaryText)"
            return true

        case .alreadyOptimal:
            if !automatic {
                statusMessage = "Clipboard image is already compact."
            }
            return false

        case .unsupported:
            if !automatic {
                statusMessage = "Could not read image from clipboard."
            }
            return false
        }
    }

    /// Puts the pre-optimization clipboard image back and suppresses immediate auto-re-optimization.
    @discardableResult
    public func restoreOriginalClipboard() -> Bool {
        guard let original = lastOriginalPayload else { return false }
        pasteboard.writeImage(original)
        let updatedCount = pasteboard.changeCount
        lastObservedChangeCount = updatedCount
        lastWrittenChangeCount = updatedCount
        if let lastRecord {
            sessionSavedBytes = max(0, sessionSavedBytes - lastRecord.savedBytes)
        }
        lastOriginalPayload = nil
        lastOptimizedPayload = nil
        lastRecord = nil
        statusMessage = "Restored original clipboard image."
        return true
    }

    /// Runs offline OCR on the clipboard image and copies any recognized text onto the pasteboard.
    @discardableResult
    public func extractTextToClipboard() async -> String? {
        guard !isWorking else { return nil }
        let initialChangeCount = pasteboard.changeCount
        guard let payload = pasteboard.readImage() else {
            statusMessage = "Copy an image or screenshot to read text from it."
            return nil
        }

        isWorking = true
        defer { isWorking = false }

        guard let text = await ocrRunner(payload), !text.isEmpty else {
            statusMessage = "No text recognized in clipboard image."
            return nil
        }

        guard pasteboard.changeCount == initialChangeCount else {
            statusMessage = "Clipboard changed; kept your latest copy."
            return nil
        }

        lastOriginalPayload = payload
        lastRecord = nil
        pasteboard.writeText(text)
        let updatedCount = pasteboard.changeCount
        lastObservedChangeCount = updatedCount
        lastWrittenChangeCount = updatedCount
        let lineCount = text.split(separator: "\n", omittingEmptySubsequences: true).count
        statusMessage = lineCount == 1 ? "Copied 1 line of text from clipboard." : "Copied \(lineCount) lines of text."
        return text
    }

    private func startWatchLoop() {
        guard watchTask == nil else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1200))
                guard let self, !Task.isCancelled else { break }
                _ = await self.pollOnce()
            }
        }
    }

    private func stopWatchLoop() {
        watchTask?.cancel()
        watchTask = nil
    }
}
