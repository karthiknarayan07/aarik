import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// One file column in a multi-file media specification comparison matrix.
public struct MediaSpecColumn: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let fileName: String
    public let kind: MetadataFileKind
    public let byteSize: Int64

    public init(
        id: String,
        url: URL,
        fileName: String,
        kind: MetadataFileKind,
        byteSize: Int64
    ) {
        self.id = id
        self.url = url
        self.fileName = fileName
        self.kind = kind
        self.byteSize = byteSize
    }
}

/// One specification row aligned 1:1 with `MediaSpecMatrixReport.columns`.
public struct MediaSpecRow: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let values: [String]
    public let hasDifference: Bool

    public init(
        id: String,
        label: String,
        values: [String],
        hasDifference: Bool? = nil
    ) {
        self.id = id
        self.label = label
        self.values = values
        self.hasDifference = hasDifference ?? Self.computeHasDifference(values)
    }

    /// True when at least two columns exist and their values vary across columns.
    public static func computeHasDifference(_ values: [String]) -> Bool {
        guard values.count >= 2 else { return false }
        let normalized = values.map { raw -> String in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "—" : trimmed
        }
        return Set(normalized).count > 1
    }
}

/// Side-by-side specification comparison across up to `MediaSpecMatrixAnalyzer.maxFiles` files.
public struct MediaSpecMatrixReport: Equatable, Sendable {
    public let columns: [MediaSpecColumn]
    public let rows: [MediaSpecRow]

    public init(columns: [MediaSpecColumn], rows: [MediaSpecRow]) {
        self.columns = columns
        self.rows = rows
    }

    /// Number of rows whose values vary across the compared files.
    public var differingRowCount: Int {
        rows.filter(\.hasDifference).count
    }

    /// Returns all rows or only the rows that differ across columns.
    public func rows(onlyDifferences: Bool) -> [MediaSpecRow] {
        onlyDifferences ? rows.filter(\.hasDifference) : rows
    }
}

/// Inspects up to `maxFiles` media and document files off `@MainActor` into a unified spec matrix.
public enum MediaSpecMatrixAnalyzer: Sendable {
    public static let maxFiles = 10

    private static let placeholder = "—"
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let dolbyVisionAtoms = ["dvcC", "dvvC", "dvwC"]

    private struct InspectedFile: Sendable {
        let column: MediaSpecColumn
        let kindText: String
        let fileSizeText: String
        let dimensions: String?
        let formatCodec: String?
        let hdrColor: String?
        let frameRate: String?
        let duration: String?
        let bitrate: String?
        let cameraAuthor: String?
        let pdfPages: String?
        let encryption: String?
    }

    /// Analyzes up to `maxFiles` URLs off the main actor and returns an aligned comparison report.
    public static func analyze(urls: [URL]) async -> MediaSpecMatrixReport {
        let limited = Array(urls.prefix(maxFiles))
        guard !limited.isEmpty else {
            return MediaSpecMatrixReport(columns: [], rows: [])
        }

        return await Task.detached(priority: .userInitiated) {
            var columnIDs: [String] = []
            columnIDs.reserveCapacity(limited.count)
            var seenPaths: Set<String> = []
            for (index, url) in limited.enumerated() {
                let path = url.standardizedFileURL.path
                if seenPaths.insert(path).inserted {
                    columnIDs.append(path)
                } else {
                    columnIDs.append("\(path)#\(index)")
                }
            }

            var results = [InspectedFile?](repeating: nil, count: limited.count)
            await withTaskGroup(of: (Int, InspectedFile).self) { group in
                for (index, url) in limited.enumerated() {
                    let columnID = columnIDs[index]
                    group.addTask {
                        let inspected = await inspectFile(url: url, columnID: columnID)
                        return (index, inspected)
                    }
                }
                for await (index, inspected) in group {
                    results[index] = inspected
                }
            }

            let inspectedFiles = results.compactMap { $0 }
            let columns = inspectedFiles.map(\.column)
            let rows = buildRows(from: inspectedFiles)
            return MediaSpecMatrixReport(columns: columns, rows: rows)
        }.value
    }

    // MARK: - Row Assembly

    private static func buildRows(from files: [InspectedFile]) -> [MediaSpecRow] {
        guard !files.isEmpty else { return [] }

        let definitions: [(id: String, label: String, extract: (InspectedFile) -> String?)] = [
            ("kind", "Kind", { $0.kindText }),
            ("fileSize", "File Size", { $0.fileSizeText }),
            ("dimensions", "Dimensions", { $0.dimensions }),
            ("formatCodec", "Format / Codec", { $0.formatCodec }),
            ("hdrColor", "HDR / Color", { $0.hdrColor }),
            ("frameRate", "Frame Rate", { $0.frameRate }),
            ("duration", "Duration", { $0.duration }),
            ("bitrate", "Bitrate", { $0.bitrate }),
            ("cameraAuthor", "Camera / Author", { $0.cameraAuthor }),
            ("pdfPages", "PDF Pages", { $0.pdfPages }),
            ("encryption", "Encryption", { $0.encryption }),
        ]

        var rows: [MediaSpecRow] = []
        rows.reserveCapacity(definitions.count)
        for def in definitions {
            let values = files.map { file -> String in
                let raw = def.extract(file)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return raw.isEmpty ? placeholder : raw
            }
            if values.allSatisfy({ $0 == placeholder }) {
                continue
            }
            rows.append(MediaSpecRow(id: def.id, label: def.label, values: values))
        }
        return rows
    }

    // MARK: - Per-File Inspection

    private static func inspectFile(url: URL, columnID: String) async -> InspectedFile {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let kind = MetadataFileKind.detect(for: url)
        let byteSize = readFileSize(of: url)
        let fileSizeText =
            if let byteSize {
                ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
            } else {
                placeholder
            }
        let column = MediaSpecColumn(
            id: columnID,
            url: url,
            fileName: url.lastPathComponent,
            kind: kind,
            byteSize: byteSize ?? 0
        )

        switch kind {
        case .video:
            return await inspectVideo(url: url, column: column, fileSizeText: fileSizeText, byteSize: byteSize)
        case .audio:
            return await inspectAudio(url: url, column: column, fileSizeText: fileSizeText, byteSize: byteSize)
        case .image:
            return inspectImage(url: url, column: column, fileSizeText: fileSizeText)
        case .pdf:
            return inspectPDF(url: url, column: column, fileSizeText: fileSizeText)
        case .other:
            let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return InspectedFile(
                column: column,
                kindText: kindLabel(for: kind),
                fileSizeText: fileSizeText,
                dimensions: nil,
                formatCodec: ext.isEmpty ? nil : ext,
                hdrColor: nil,
                frameRate: nil,
                duration: nil,
                bitrate: nil,
                cameraAuthor: nil,
                pdfPages: nil,
                encryption: nil
            )
        }
    }

    // MARK: - Video & Audio (AVURLAsset)

    private static func inspectVideo(
        url: URL,
        column: MediaSpecColumn,
        fileSizeText: String,
        byteSize: Int64?
    ) async -> InspectedFile {
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.load(.tracks)) ?? []
        let videoTracks = tracks.filter { $0.mediaType == .video }
        var primaryVideo: AVAssetTrack?
        for track in videoTracks {
            if (try? await track.load(.isEnabled)) == true {
                primaryVideo = track
                break
            }
        }
        primaryVideo = primaryVideo ?? videoTracks.first

        let durationSeconds = (try? await asset.load(.duration))?.seconds
        let validDuration: Double? =
            if let durationSeconds, durationSeconds.isFinite, durationSeconds > 0 {
                durationSeconds
            } else {
                nil
            }

        var dimensions: String?
        var formatCodec: String?
        var hdrColor: String?
        var frameRate: String?
        var estimatedBitrate: Double?

        if let videoTrack = primaryVideo {
            if let (naturalSize, fps, transform) = try? await videoTrack.load(
                .naturalSize, .nominalFrameRate, .preferredTransform)
            {
                let displayed = naturalSize.applying(transform)
                let width = Int(abs(displayed.width).rounded())
                let height = Int(abs(displayed.height).rounded())
                if width > 0, height > 0 {
                    dimensions = "\(width) × \(height)"
                }
                if fps > 0 {
                    frameRate = formatFrameRate(Double(fps))
                }
            }

            if let (dataRate, descriptions) = try? await videoTrack.load(.estimatedDataRate, .formatDescriptions) {
                if dataRate > 0 {
                    estimatedBitrate = Double(dataRate)
                }
                if let desc = descriptions.first {
                    formatCodec = videoCodecLabel(from: desc, fallbackExtension: url.pathExtension)
                    hdrColor = videoHDRColorLabel(from: desc)
                }
            }
        }

        if formatCodec == nil {
            let ext = url.pathExtension.uppercased()
            formatCodec = ext.isEmpty ? nil : ext
        }

        if estimatedBitrate == nil, let byteSize, byteSize > 0, let validDuration {
            estimatedBitrate = (Double(byteSize) * 8.0) / validDuration
        }

        let cameraAuthor = await extractAVCameraOrAuthor(from: asset)

        return InspectedFile(
            column: column,
            kindText: kindLabel(for: .video),
            fileSizeText: fileSizeText,
            dimensions: dimensions,
            formatCodec: formatCodec,
            hdrColor: hdrColor,
            frameRate: frameRate,
            duration: validDuration.map(formatDuration),
            bitrate: estimatedBitrate.map(formatBitrate),
            cameraAuthor: cameraAuthor,
            pdfPages: nil,
            encryption: nil
        )
    }

    private static func inspectAudio(
        url: URL,
        column: MediaSpecColumn,
        fileSizeText: String,
        byteSize: Int64?
    ) async -> InspectedFile {
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.load(.tracks)) ?? []
        let audioTrack = tracks.first { $0.mediaType == .audio }

        let durationSeconds = (try? await asset.load(.duration))?.seconds
        let validDuration: Double? =
            if let durationSeconds, durationSeconds.isFinite, durationSeconds > 0 {
                durationSeconds
            } else {
                nil
            }

        var formatCodec: String?
        var estimatedBitrate: Double?

        if let audioTrack,
            let (dataRate, descriptions) = try? await audioTrack.load(.estimatedDataRate, .formatDescriptions)
        {
            if dataRate > 0 {
                estimatedBitrate = Double(dataRate)
            }
            if let desc = descriptions.first {
                formatCodec = audioCodecLabel(from: desc, fallbackExtension: url.pathExtension)
            }
        }

        if formatCodec == nil {
            let ext = url.pathExtension.uppercased()
            formatCodec = ext.isEmpty ? nil : ext
        }

        if estimatedBitrate == nil, let byteSize, byteSize > 0, let validDuration {
            estimatedBitrate = (Double(byteSize) * 8.0) / validDuration
        }

        let cameraAuthor = await extractAVCameraOrAuthor(from: asset)

        return InspectedFile(
            column: column,
            kindText: kindLabel(for: .audio),
            fileSizeText: fileSizeText,
            dimensions: nil,
            formatCodec: formatCodec,
            hdrColor: nil,
            frameRate: nil,
            duration: validDuration.map(formatDuration),
            bitrate: estimatedBitrate.map(formatBitrate),
            cameraAuthor: cameraAuthor,
            pdfPages: nil,
            encryption: nil
        )
    }

    private static func extractAVCameraOrAuthor(from asset: AVURLAsset) async -> String? {
        guard let metadata = try? await asset.load(.metadata), !metadata.isEmpty else { return nil }
        var make: String?
        var model: String?
        var lens: String?
        var author: String?

        for item in metadata {
            let rawKey = (item.key as? String) ?? item.identifier?.rawValue ?? ""
            let commonKey = item.commonKey
            let isMake = commonKey == .commonKeyMake || rawKey == "com.apple.quicktime.make"
            let isModel = commonKey == .commonKeyModel || rawKey == "com.apple.quicktime.model"
            let isLens = rawKey == "com.apple.quicktime.camera.lens_model"
            let isAuthor =
                commonKey == .commonKeyAuthor || commonKey == .commonKeyArtist
                || rawKey == "com.apple.quicktime.author" || rawKey == "com.apple.quicktime.artist"
            guard isMake || isModel || isLens || isAuthor else { continue }

            guard let value = (try? await item.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines),
                !value.isEmpty
            else { continue }

            if isMake, make == nil { make = value }
            if isModel, model == nil { model = value }
            if isLens, lens == nil { lens = value }
            if isAuthor, author == nil { author = value }
        }

        return combineCameraOrAuthor(make: make, model: model, lens: lens, author: author)
    }

    // MARK: - Image (CGImageSource)

    private static func inspectImage(
        url: URL,
        column: MediaSpecColumn,
        fileSizeText: String
    ) -> InspectedFile {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
            let ext = url.pathExtension.uppercased()
            return InspectedFile(
                column: column,
                kindText: kindLabel(for: .image),
                fileSizeText: fileSizeText,
                dimensions: nil,
                formatCodec: ext.isEmpty ? nil : ext,
                hdrColor: nil,
                frameRate: nil,
                duration: nil,
                bitrate: nil,
                cameraAuthor: nil,
                pdfPages: nil,
                encryption: nil
            )
        }

        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]

        let rawWidth = doubleValue(props[kCGImagePropertyPixelWidth as String]) ?? 0
        let rawHeight = doubleValue(props[kCGImagePropertyPixelHeight as String]) ?? 0
        let orientation =
            intValue(props[kCGImagePropertyOrientation as String])
            ?? intValue(tiff?[kCGImagePropertyTIFFOrientation as String])
            ?? 1
        let swappedAxes = (5...8).contains(orientation)
        let width = Int((swappedAxes ? rawHeight : rawWidth).rounded())
        let height = Int((swappedAxes ? rawWidth : rawHeight).rounded())

        let dpi =
            doubleValue(props[kCGImagePropertyDPIWidth as String])
            ?? doubleValue(props[kCGImagePropertyDPIHeight as String])
        var dimensions: String?
        if width > 0, height > 0 {
            if let dpi, dpi > 0 {
                dimensions = "\(width) × \(height) · \(Int(dpi.rounded())) DPI"
            } else {
                dimensions = "\(width) × \(height)"
            }
        }

        let utiString = CGImageSourceGetType(source) as String?
        let baseFormat = imageFormatLabel(utiString: utiString, fallbackExtension: url.pathExtension)
        let bitDepth = intValue(props[kCGImagePropertyDepth as String])
        let formatCodec: String? =
            switch (baseFormat, bitDepth) {
            case (let format?, let depth?) where depth > 0:
                "\(format) · \(depth)-bit"
            case (let format?, _):
                format
            default:
                nil
            }

        let hasGainMap = hasImageAuxiliaryData(
            source: source,
            types: [
                kCGImageAuxiliaryDataTypeHDRGainMap as String,
                "urn:com:apple:photo:2020:aux:hdrgainmap",
                kCGImageAuxiliaryDataTypeISOGainMap as String,
            ]
        )
        let colorProfile =
            (props[kCGImagePropertyProfileName as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let colorModel =
            (props[kCGImagePropertyColorModel as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryColor = (colorProfile?.isEmpty == false ? colorProfile : nil)
            ?? (colorModel?.isEmpty == false ? colorModel : nil)
        let hdrColor: String? =
            if hasGainMap, let primaryColor {
                "HDR Gain Map · \(primaryColor)"
            } else if hasGainMap {
                "HDR Gain Map"
            } else {
                primaryColor
            }

        let make = (tiff?[kCGImagePropertyTIFFMake as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (tiff?[kCGImagePropertyTIFFModel as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lens = (exif?[kCGImagePropertyExifLensModel as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = (tiff?[kCGImagePropertyTIFFArtist as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cameraAuthor = combineCameraOrAuthor(make: make, model: model, lens: lens, author: artist)

        return InspectedFile(
            column: column,
            kindText: kindLabel(for: .image),
            fileSizeText: fileSizeText,
            dimensions: dimensions,
            formatCodec: formatCodec,
            hdrColor: hdrColor,
            frameRate: nil,
            duration: nil,
            bitrate: nil,
            cameraAuthor: cameraAuthor,
            pdfPages: nil,
            encryption: nil
        )
    }

    // MARK: - PDF (PDFDocument)

    private static func inspectPDF(
        url: URL,
        column: MediaSpecColumn,
        fileSizeText: String
    ) -> InspectedFile {
        guard let doc = PDFDocument(url: url) else {
            return InspectedFile(
                column: column,
                kindText: kindLabel(for: .pdf),
                fileSizeText: fileSizeText,
                dimensions: nil,
                formatCodec: "PDF",
                hdrColor: nil,
                frameRate: nil,
                duration: nil,
                bitrate: nil,
                cameraAuthor: nil,
                pdfPages: nil,
                encryption: nil
            )
        }

        let pageBounds = doc.page(at: 0)?.bounds(for: .mediaBox)
        let dimensions: String? =
            if let pageBounds, pageBounds.width > 0, pageBounds.height > 0 {
                "\(Int(pageBounds.width.rounded())) × \(Int(pageBounds.height.rounded())) pt"
            } else {
                nil
            }

        let version =
            doc.majorVersion > 0 ? "PDF \(doc.majorVersion).\(doc.minorVersion)" : "PDF"

        let attrs = doc.documentAttributes ?? [:]
        let author = (attrs[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let creator = (attrs[PDFDocumentAttribute.creatorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cameraAuthor: String? =
            if let author, !author.isEmpty {
                author
            } else if let creator, !creator.isEmpty {
                creator
            } else {
                nil
            }

        let encryption: String =
            if doc.isEncrypted {
                doc.isLocked ? "Encrypted (Locked)" : "Encrypted"
            } else {
                "None"
            }

        return InspectedFile(
            column: column,
            kindText: kindLabel(for: .pdf),
            fileSizeText: fileSizeText,
            dimensions: dimensions,
            formatCodec: version,
            hdrColor: nil,
            frameRate: nil,
            duration: nil,
            bitrate: nil,
            cameraAuthor: cameraAuthor,
            pdfPages: "\(doc.pageCount)",
            encryption: encryption
        )
    }

    // MARK: - Formatting & Codec Helpers

    private static func readFileSize(of url: URL) -> Int64? {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            return Int64(size)
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
            let number = attrs[.size] as? NSNumber
        {
            return number.int64Value
        }
        return nil
    }

    private static func kindLabel(for kind: MetadataFileKind) -> String {
        switch kind {
        case .image: "Image"
        case .video: "Video"
        case .audio: "Audio"
        case .pdf: "PDF"
        case .other: "File"
        }
    }

    private static func fourCC(_ code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(bytes: bytes, encoding: .macOSRoman) ?? String(format: "0x%08x", code)
    }

    private static func videoCodecLabel(from description: CMFormatDescription, fallbackExtension: String) -> String {
        let code = fourCC(CMFormatDescriptionGetMediaSubType(description)).trimmingCharacters(in: .whitespaces)
        switch code {
        case "hvc1", "hev1":
            return "HEVC (\(code))"
        case "avc1", "avc3":
            return "H.264 (\(code))"
        case "ap4h", "ap4x", "apch", "apcn", "apcs", "apco":
            return "ProRes (\(code))"
        case "av01":
            return "AV1 (\(code))"
        case "vp09":
            return "VP9 (\(code))"
        case "mp4v":
            return "MPEG-4 (\(code))"
        default:
            if !code.isEmpty {
                return code
            }
            return fallbackExtension.uppercased()
        }
    }

    private static func audioCodecLabel(from description: CMFormatDescription, fallbackExtension: String) -> String {
        guard let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else {
            return fallbackExtension.uppercased()
        }
        let code = fourCC(asbd.mFormatID).trimmingCharacters(in: .whitespaces)
        let codecName: String =
            switch code.lowercased() {
            case "aac", "aacp", "aach": "AAC"
            case "alac": "ALAC"
            case "flac": "FLAC"
            case ".mp3": "MP3"
            case "lpcm": "PCM"
            case "opus": "Opus"
            default: code.isEmpty ? fallbackExtension.uppercased() : code.uppercased()
            }
        var parts = [codecName]
        if asbd.mSampleRate > 0 {
            let kHz = asbd.mSampleRate / 1000.0
            let sampleText =
                abs(kHz.rounded() - kHz) < 0.05
                ? "\(Int(kHz.rounded())) kHz"
                : String(format: "%.1f kHz", locale: posixLocale, kHz)
            parts.append(sampleText)
        }
        if asbd.mChannelsPerFrame > 0 {
            parts.append("\(asbd.mChannelsPerFrame) ch")
        }
        return parts.joined(separator: " · ")
    }

    private static func videoHDRColorLabel(from description: CMFormatDescription) -> String? {
        let transfer =
            CMFormatDescriptionGetExtension(
                description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        let primaries =
            CMFormatDescriptionGetExtension(
                description, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String

        let hasDolbyVision: Bool
        if let atoms = CMFormatDescriptionGetExtension(
            description, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        {
            hasDolbyVision = dolbyVisionAtoms.contains { atoms[$0] != nil }
        } else {
            hasDolbyVision = false
        }

        let hlgTransfer = kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String
        let pqTransfer = kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
        let bt709Transfer = kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String
        let bt2020Primaries = kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String
        let p3Primaries = kCMFormatDescriptionColorPrimaries_P3_D65 as String
        let bt709Primaries = kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String

        let transferLabel: String? =
            if let transfer {
                switch transfer {
                case hlgTransfer: "HDR (HLG)"
                case pqTransfer: "HDR10 (PQ)"
                case bt709Transfer: "SDR (Rec. 709)"
                case "IEC_sRGB": "SDR (sRGB)"
                case "Linear": "Linear"
                default: transfer
                }
            } else {
                nil
            }

        if hasDolbyVision {
            if let transferLabel, transferLabel.hasPrefix("HDR") {
                return "Dolby Vision · \(transferLabel)"
            }
            return "Dolby Vision"
        }

        if let transferLabel {
            if transferLabel == "SDR (Rec. 709)", primaries == p3Primaries {
                return "SDR (Display P3)"
            }
            return transferLabel
        }

        if let primaries {
            switch primaries {
            case bt2020Primaries: return "Rec. 2020"
            case p3Primaries: return "Display P3"
            case bt709Primaries: return "SDR (Rec. 709)"
            default: return primaries
            }
        }
        return nil
    }

    private static func imageFormatLabel(utiString: String?, fallbackExtension: String) -> String? {
        if let utiString {
            switch utiString {
            case "public.jpeg": return "JPEG"
            case "public.png": return "PNG"
            case "public.heic": return "HEIC"
            case "public.heif": return "HEIF"
            case "public.tiff": return "TIFF"
            case "org.webmproject.webp": return "WebP"
            case "com.compuserve.gif": return "GIF"
            default:
                if let ext = UTType(utiString)?.preferredFilenameExtension?.uppercased(), !ext.isEmpty {
                    return ext
                }
            }
        }
        let ext = fallbackExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return ext.isEmpty ? nil : ext
    }

    private static func hasImageAuxiliaryData(source: CGImageSource, types: [String]) -> Bool {
        for type in types {
            if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type as CFString) != nil {
                return true
            }
        }
        return false
    }

    private static func combineCameraOrAuthor(
        make: String?,
        model: String?,
        lens: String?,
        author: String?
    ) -> String? {
        let cleanMake = make?.isEmpty == false ? make : nil
        let cleanModel = model?.isEmpty == false ? model : nil
        let cleanLens = lens?.isEmpty == false ? lens : nil
        let cleanAuthor = author?.isEmpty == false ? author : nil

        var cameraPart: String?
        if let cleanMake, let cleanModel {
            if cleanModel.lowercased().hasPrefix(cleanMake.lowercased()) {
                cameraPart = cleanModel
            } else {
                cameraPart = "\(cleanMake) \(cleanModel)"
            }
        } else {
            cameraPart = cleanModel ?? cleanMake
        }

        var parts: [String] = []
        if let cameraPart { parts.append(cameraPart) }
        if let cleanLens { parts.append(cleanLens) }
        if parts.isEmpty, let cleanAuthor { parts.append(cleanAuthor) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func formatFrameRate(_ fps: Double) -> String {
        if abs(fps.rounded() - fps) < 0.05 {
            return "\(Int(fps.rounded())) fps"
        }
        return String(format: "%.2f fps", locale: posixLocale, fps)
    }

    private static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return placeholder }
        if seconds < 60 {
            return String(format: "%.1f s", locale: posixLocale, seconds)
        }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", locale: posixLocale, hours, minutes, secs)
        }
        return String(format: "%d:%02d", locale: posixLocale, minutes, secs)
    }

    private static func formatBitrate(_ bitsPerSecond: Double) -> String {
        guard bitsPerSecond.isFinite, bitsPerSecond > 0 else { return placeholder }
        if bitsPerSecond >= 1_000_000 {
            return String(format: "%.1f Mbps", locale: posixLocale, bitsPerSecond / 1_000_000.0)
        }
        if bitsPerSecond >= 1_000 {
            return String(format: "%.0f kbps", locale: posixLocale, bitsPerSecond / 1_000.0)
        }
        return "\(Int(bitsPerSecond.rounded())) bps"
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? Double { return n }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? Int { return n }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }
}

/// Formats a `MediaSpecMatrixReport` as a GitHub-Flavored Markdown table or RFC-4180 CSV.
public enum MediaSpecMatrixExporter: Sendable {
    /// Exports the report as a GFM pipe table with `|` and line breaks safely escaped.
    public static func markdown(_ report: MediaSpecMatrixReport, onlyDifferences: Bool = false) -> String {
        guard !report.columns.isEmpty else { return "" }
        let selectedRows = report.rows(onlyDifferences: onlyDifferences)
        let headers = ["Spec"] + report.columns.map(\.fileName)
        var lines: [String] = []
        lines.reserveCapacity(selectedRows.count + 2)
        lines.append("| " + headers.map(escapeMarkdownCell).joined(separator: " | ") + " |")
        lines.append("| " + Array(repeating: "---", count: headers.count).joined(separator: " | ") + " |")
        for row in selectedRows {
            let cells = [row.label] + alignedValues(for: row, columnCount: report.columns.count)
            lines.append("| " + cells.map(escapeMarkdownCell).joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    /// Exports the report as strict RFC-4180 CSV (quoting fields containing commas, quotes, or newlines).
    public static func csv(_ report: MediaSpecMatrixReport, onlyDifferences: Bool = false) -> String {
        guard !report.columns.isEmpty else { return "" }
        let selectedRows = report.rows(onlyDifferences: onlyDifferences)
        let headers = ["Spec"] + report.columns.map(\.fileName)
        var lines: [String] = []
        lines.reserveCapacity(selectedRows.count + 1)
        lines.append(headers.map(escapeCSVField).joined(separator: ","))
        for row in selectedRows {
            let cells = [row.label] + alignedValues(for: row, columnCount: report.columns.count)
            lines.append(cells.map(escapeCSVField).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    private static func alignedValues(for row: MediaSpecRow, columnCount: Int) -> [String] {
        if row.values.count == columnCount {
            return row.values
        }
        if row.values.count > columnCount {
            return Array(row.values.prefix(columnCount))
        }
        return row.values + Array(repeating: "—", count: columnCount - row.values.count)
    }

    private static func escapeMarkdownCell(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
    }

    private static func escapeCSVField(_ field: String) -> String {
        let needsQuotes =
            field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        guard needsQuotes else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
