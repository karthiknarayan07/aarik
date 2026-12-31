import AVFoundation
import Foundation
import ImageIO
import PDFKit

/// Source of the detected capture timestamp for a file.
public enum CaptureDateOrigin: String, Sendable, Equatable {
    case embeddedEXIF = "EXIF Capture Date"
    case embeddedVideo = "QuickTime Creation Date"
    case embeddedPDF = "PDF Creation Date"
    case fileSystemCreated = "File Creation Date"
}

/// How file dates should be updated.
public enum DateFixMode: Equatable, Sendable {
    /// Align filesystem creation & modification dates with the embedded capture date.
    case syncFileDatesToCapture
    /// Shift the resolved capture date (and filesystem dates) by a fixed delta in seconds (for wrong camera timezone).
    case shift(seconds: TimeInterval)
}

/// Preview entry showing the original, detected, and target timestamp for one file.
public struct CaptureDatePreview: Identifiable, Equatable, Sendable {
    public var id: String { url.standardizedFileURL.path }
    public let url: URL
    public let origin: CaptureDateOrigin
    public let currentFileDate: Date?
    public let detectedCaptureDate: Date
    public let proposedDate: Date

    public init(
        url: URL,
        origin: CaptureDateOrigin,
        currentFileDate: Date?,
        detectedCaptureDate: Date,
        proposedDate: Date
    ) {
        self.url = url
        self.origin = origin
        self.currentFileDate = currentFileDate
        self.detectedCaptureDate = detectedCaptureDate
        self.proposedDate = proposedDate
    }
}

/// Previous file dates stored per URL so any applied batch change can be reverted completely.
public struct CaptureDateUndoReceipt: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let url: URL
        public let previousCreationDate: Date?
        public let previousModificationDate: Date?
    }

    public let entries: [Entry]
    public let appliedDateDescription: String
}

/// Reads EXIF / QuickTime / PDF capture dates and synchronizes or shifts filesystem timestamps with 1-click Undo.
public enum CaptureDateFixer {
    /// Reads capture dates for all supplied URLs and builds a live preview of proposed changes.
    public static func preview(urls: [URL], mode: DateFixMode) async -> [CaptureDatePreview] {
        guard !urls.isEmpty else { return [] }
        let worker = Task.detached(priority: .userInitiated) { () -> [CaptureDatePreview] in
            var results: [CaptureDatePreview] = []
            results.reserveCapacity(urls.count)
            for url in urls {
                if Task.isCancelled { return [] }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                let fileCreated = values?.creationDate
                let (origin, detected) = await detectCaptureDate(of: url, fallbackFileDate: fileCreated)
                if Task.isCancelled { return [] }
                let proposed: Date =
                    switch mode {
                    case .syncFileDatesToCapture: detected
                    case .shift(let seconds): detected.addingTimeInterval(seconds)
                    }
                results.append(
                    CaptureDatePreview(
                        url: url,
                        origin: origin,
                        currentFileDate: fileCreated,
                        detectedCaptureDate: detected,
                        proposedDate: proposed))
            }
            return results
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Applies the previewed timestamps to the files' filesystem metadata and returns an Undo receipt.
    public static func apply(previews: [CaptureDatePreview]) throws -> CaptureDateUndoReceipt {
        var undoEntries: [CaptureDateUndoReceipt.Entry] = []

        do {
            for item in previews {
                var targetURL = item.url
                targetURL.removeAllCachedResourceValues()
                let currentValues = try targetURL.resourceValues(forKeys: [
                    .creationDateKey, .contentModificationDateKey,
                ])
                undoEntries.append(
                    CaptureDateUndoReceipt.Entry(
                        url: item.url,
                        previousCreationDate: currentValues.creationDate,
                        previousModificationDate: currentValues.contentModificationDate))

                var updated = URLResourceValues()
                updated.creationDate = item.proposedDate
                updated.contentModificationDate = item.proposedDate
                try targetURL.setResourceValues(updated)
            }
        } catch {
            // Roll back already touched files if an intermediate permission error happens.
            let partial = CaptureDateUndoReceipt(entries: undoEntries, appliedDateDescription: "")
            try? undo(partial)
            throw error
        }

        let summary =
            previews.count == 1 ? "Updated dates on 1 file" : "Updated dates on \(previews.count) files"
        return CaptureDateUndoReceipt(entries: undoEntries, appliedDateDescription: summary)
    }

    /// Restores the original filesystem creation and modification dates from `receipt`.
    public static func undo(_ receipt: CaptureDateUndoReceipt) throws {
        for entry in receipt.entries {
            var url = entry.url
            var updated = URLResourceValues()
            if let c = entry.previousCreationDate { updated.creationDate = c }
            if let m = entry.previousModificationDate { updated.contentModificationDate = m }
            if entry.previousCreationDate != nil || entry.previousModificationDate != nil {
                try url.setResourceValues(updated)
            }
        }
    }

    /// Resolves embedded capture timestamp if available, otherwise falls back to file creation date / Date().
    public static func detectCaptureDate(
        of url: URL, fallbackFileDate: Date? = nil
    ) async -> (origin: CaptureDateOrigin, date: Date) {
        switch MetadataFileKind.detect(for: url) {
        case .image:
            if let exifDate = await Task.detached(
                priority: .userInitiated,
                operation: {
                    exifCaptureDate(of: url)
                }
            ).value {
                return (.embeddedEXIF, exifDate)
            }
        case .video, .audio:
            let asset = AVURLAsset(url: url)
            if let creationItem = try? await asset.load(.creationDate),
                let date = try? await creationItem.load(.dateValue)
            {
                return (.embeddedVideo, date)
            }
        case .pdf:
            if let pdfDate = await Task.detached(
                priority: .userInitiated,
                operation: {
                    pdfCreationDate(of: url)
                }
            ).value {
                return (.embeddedPDF, pdfDate)
            }
        case .other:
            break
        }

        if let fallbackFileDate {
            return (.fileSystemCreated, fallbackFileDate)
        }
        let diskCreated = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        return (.fileSystemCreated, diskCreated)
    }

    static func exifCaptureDate(of url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        else { return nil }

        let rawString =
            (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
            ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
        guard let rawString else { return nil }

        let offsetString = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String
        return parseEXIFDate(rawString, offset: offsetString)
    }

    static func parseEXIFDate(_ string: String, offset: String? = nil) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let offset, let zone = TimeZone(identifier: "GMT\(offset)") {
            formatter.timeZone = zone
        } else {
            formatter.timeZone = .current
        }
        return formatter.date(from: string.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func pdfCreationDate(of url: URL) -> Date? {
        guard let doc = PDFDocument(url: url) else { return nil }
        return doc.documentAttributes?[PDFDocumentAttribute.creationDateAttribute] as? Date
    }
}
