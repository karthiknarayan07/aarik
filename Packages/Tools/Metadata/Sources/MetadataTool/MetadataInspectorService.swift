import AppCore
import Foundation
import ImageIO
import MediaEngine
import PDFKit

/// Side-by-side comparison result reusing `AppCore`'s `MetadataReport`.
public struct MetadataComparisonResult: Sendable, Equatable {
    public let firstURL: URL
    public let secondURL: URL
    public let firstInventory: MetadataInventory
    public let secondInventory: MetadataInventory
    public let diff: MetadataReport
    public let addedItems: [MetadataItem]

    public init(
        firstURL: URL,
        secondURL: URL,
        firstInventory: MetadataInventory,
        secondInventory: MetadataInventory,
        diff: MetadataReport,
        addedItems: [MetadataItem]
    ) {
        self.firstURL = firstURL
        self.secondURL = secondURL
        self.firstInventory = firstInventory
        self.secondInventory = secondInventory
        self.diff = diff
        self.addedItems = addedItems
    }
}

/// Inspects metadata across Images, Video, Audio, and PDFs into unified `MetadataInventory` models and flags
/// privacy-identifying entries.
public enum MetadataInspectorService {
    private static let identifyingKeys: Set<String> = [
        "exif.UserComment", "exif.BodySerialNumber", "exif.LensSerialNumber", "exif.CameraOwnerName",
        "tiff.Make", "tiff.Model", "tiff.Software", "tiff.Artist", "tiff.Copyright",
        "qt.com.apple.quicktime.make", "qt.com.apple.quicktime.model", "qt.com.apple.quicktime.software",
        "qt.com.apple.quicktime.author", "qt.com.apple.quicktime.location.ISO6709",
        "pdf.author", "pdf.creator", "pdf.producer", "pdf.subject", "pdf.keywords",
    ]

    /// True if an item exposes location, author, software, or camera hardware/serial identity.
    public static func isPrivacySensitive(_ item: MetadataItem) -> Bool {
        if item.category == .location { return true }
        if identifyingKeys.contains(item.key) { return true }
        let lowered = item.key.lowercased()
        return lowered.contains("location") || lowered.contains("gps") || lowered.contains("serial")
            || lowered.contains("author") || lowered.contains("creator") || lowered.contains("iptc.")
    }

    /// Reads a normalized `MetadataInventory` for any supported file (image, video, audio, or PDF).
    public static func inventory(of url: URL) async throws -> MetadataInventory {
        switch MetadataFileKind.detect(for: url) {
        case .image:
            return try await Task.detached(priority: .userInitiated) {
                try imageInventorySync(of: url)
            }.value
        case .video, .audio:
            return try await MediaInspector().inventory(of: url)
        case .pdf:
            return try await Task.detached(priority: .userInitiated) {
                try pdfInventory(of: url)
            }.value
        case .other:
            return try await Task.detached(priority: .userInitiated) {
                try fileSystemOnlyInventory(of: url)
            }.value
        }
    }

    /// Compares two files using `MetadataDiff.report`.
    public static func compare(first: URL, second: URL) async throws -> MetadataComparisonResult {
        async let left = inventory(of: first)
        async let right = inventory(of: second)
        let (firstInventory, secondInventory) = try await (left, right)
        let diff = MetadataDiff.report(source: firstInventory, output: secondInventory)
        let reverseDiff = MetadataDiff.report(source: secondInventory, output: firstInventory)
        return MetadataComparisonResult(
            firstURL: first,
            secondURL: second,
            firstInventory: firstInventory,
            secondInventory: secondInventory,
            diff: diff,
            addedItems: reverseDiff.lost)
    }

    static func imageInventorySync(of url: URL) throws -> MetadataInventory {
        var base = try ImageInspector().inventory(of: url)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return base }

        // Ensure IPTC / EXIF UserComment / Serial / MakerApple appear clearly for inspection & scrubbing checks.
        if let exif = raw[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            appendIfMissing(
                to: &base.items, key: "exif.UserComment", category: .other, displayName: "Comment",
                value: exif[kCGImagePropertyExifUserComment])
            appendIfMissing(
                to: &base.items, key: "exif.BodySerialNumber", category: .camera, displayName: "Body Serial Number",
                value: exif[kCGImagePropertyExifBodySerialNumber])
            appendIfMissing(
                to: &base.items, key: "exif.CameraOwnerName", category: .camera, displayName: "Owner Name",
                value: exif[kCGImagePropertyExifCameraOwnerName])
        }
        if let tiff = raw[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            appendIfMissing(
                to: &base.items, key: "tiff.Artist", category: .other, displayName: "Artist",
                value: tiff[kCGImagePropertyTIFFArtist])
            appendIfMissing(
                to: &base.items, key: "tiff.Software", category: .camera, displayName: "Software",
                value: tiff[kCGImagePropertyTIFFSoftware])
        }
        if let iptc = raw[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            for (k, v) in iptc {
                appendIfMissing(
                    to: &base.items, key: "iptc.\(k)", category: .other, displayName: "IPTC \(k)", value: v)
            }
        }
        if raw[kCGImagePropertyMakerAppleDictionary] != nil {
            appendIfMissing(
                to: &base.items, key: "makerApple.present", category: .camera, displayName: "Apple Maker Note",
                value: "Present")
        }
        return base
    }

    private static func pdfInventory(of url: URL) throws -> MetadataInventory {
        guard let doc = PDFDocument(url: url) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var items: [MetadataItem] = []
        items.append(
            MetadataItem(
                key: "pdf.pageCount", category: .other, displayName: "Pages", value: "\(doc.pageCount)"))
        items.append(
            MetadataItem(
                key: "pdf.encrypted", category: .other, displayName: "Encrypted",
                value: doc.isEncrypted ? "Yes" : "No"))

        let attrs = doc.documentAttributes ?? [:]
        let mappings: [(PDFDocumentAttribute, String, MetadataCategory, String)] = [
            (.titleAttribute, "pdf.title", .other, "Title"),
            (.authorAttribute, "pdf.author", .other, "Author"),
            (.creatorAttribute, "pdf.creator", .other, "Creator App"),
            (.producerAttribute, "pdf.producer", .other, "PDF Producer"),
            (.subjectAttribute, "pdf.subject", .other, "Subject"),
        ]
        for (attr, key, cat, label) in mappings {
            if let text = attrs[attr] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(MetadataItem(key: key, category: cat, displayName: label, value: text))
            }
        }
        if let keywords = attrs[PDFDocumentAttribute.keywordsAttribute] as? [String], !keywords.isEmpty {
            items.append(
                MetadataItem(
                    key: "pdf.keywords", category: .other, displayName: "Keywords",
                    value: keywords.joined(separator: ", ")))
        }
        if let created = attrs[PDFDocumentAttribute.creationDateAttribute] as? Date {
            items.append(
                MetadataItem(
                    key: "pdf.creationDate", category: .date, displayName: "PDF Creation Date",
                    value: ISO8601DateFormatter().string(from: created)))
        }
        if let modified = attrs[PDFDocumentAttribute.modificationDateAttribute] as? Date {
            items.append(
                MetadataItem(
                    key: "pdf.modificationDate", category: .date, displayName: "PDF Modified Date",
                    value: ISO8601DateFormatter().string(from: modified)))
        }

        items.append(contentsOf: fileSystemItems(for: url))
        return MetadataInventory(items: items)
    }

    private static func fileSystemOnlyInventory(of url: URL) throws -> MetadataInventory {
        MetadataInventory(items: fileSystemItems(for: url))
    }

    private static func fileSystemItems(for url: URL) -> [MetadataItem] {
        guard
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        else { return [] }
        var items: [MetadataItem] = []
        if let bytes = values.fileSize {
            items.append(
                MetadataItem(
                    key: "fs.size", category: .fileSystem, displayName: "File Size",
                    value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))
        }
        if let created = values.creationDate {
            items.append(
                MetadataItem(
                    key: "fs.created", category: .date, displayName: "Created",
                    value: ISO8601DateFormatter().string(from: created)))
        }
        if let modified = values.contentModificationDate {
            items.append(
                MetadataItem(
                    key: "fs.modified", category: .date, displayName: "Modified",
                    value: ISO8601DateFormatter().string(from: modified)))
        }
        return items
    }

    private static func appendIfMissing(
        to items: inout [MetadataItem], key: String, category: MetadataCategory, displayName: String, value: Any?
    ) {
        guard let value, !items.contains(where: { $0.key == key }) else { return }
        let stringValue = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stringValue.isEmpty else { return }
        items.append(MetadataItem(key: key, category: category, displayName: displayName, value: stringValue))
    }
}
