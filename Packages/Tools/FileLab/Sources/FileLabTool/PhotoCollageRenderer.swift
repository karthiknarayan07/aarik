import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MediaEngine
import UniformTypeIdentifiers

public enum CollageLayoutStyle: String, CaseIterable, Identifiable, Sendable {
    case sideBySide = "side-by-side"
    case grid2x2 = "grid-2x2"
    case grid3x3 = "grid-3x3"
    case autoGrid = "auto-grid"
    case horizontalStrip = "horizontal-strip"
    case verticalStrip = "vertical-strip"
    case featuredPlusStrip = "featured-plus-strip"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sideBySide: "Side by Side"
        case .grid2x2: "2×2 Grid"
        case .grid3x3: "3×3 Grid"
        case .autoGrid: "Auto Grid"
        case .horizontalStrip: "Horizontal Strip"
        case .verticalStrip: "Vertical Strip"
        case .featuredPlusStrip: "Featured + Strip"
        }
    }

    public var systemImage: String {
        switch self {
        case .sideBySide: "rectangle.split.2x1"
        case .grid2x2: "square.grid.2x2"
        case .grid3x3: "square.grid.3x3"
        case .autoGrid: "rectangle.3.group"
        case .horizontalStrip: "rectangle.split.3x1"
        case .verticalStrip: "rectangle.split.1x2"
        case .featuredPlusStrip: "rectangle.topthird.inset.filled"
        }
    }
}

public enum CollageAspectPreset: String, CaseIterable, Identifiable, Sendable {
    case square1x1 = "square-1x1"
    case landscape16x9 = "landscape-16x9"
    case classic4x3 = "classic-4x3"
    case portrait9x16 = "portrait-9x16"
    case print4x5 = "print-4x5"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .square1x1: "1:1 Square"
        case .landscape16x9: "16:9 Wide"
        case .classic4x3: "4:3 Classic"
        case .portrait9x16: "9:16 Story"
        case .print4x5: "4:5 Print"
        }
    }

    public var pixelSize: CGSize {
        switch self {
        case .square1x1: CGSize(width: 2048, height: 2048)
        case .landscape16x9: CGSize(width: 2400, height: 1350)
        case .classic4x3: CGSize(width: 2400, height: 1800)
        case .portrait9x16: CGSize(width: 1350, height: 2400)
        case .print4x5: CGSize(width: 1920, height: 2400)
        }
    }

    public var dimensionsLabel: String {
        let size = pixelSize
        return "\(Int(size.width))×\(Int(size.height))"
    }
}

public enum CollageBackgroundStyle: String, CaseIterable, Identifiable, Sendable {
    case white
    case black
    case warmPaper = "warm-paper"
    case midnightGradient = "midnight-gradient"
    case sunsetGradient = "sunset-gradient"
    case oceanGradient = "ocean-gradient"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .white: "White"
        case .black: "Black"
        case .warmPaper: "Warm Paper"
        case .midnightGradient: "Midnight"
        case .sunsetGradient: "Sunset"
        case .oceanGradient: "Ocean"
        }
    }

    public var isGradient: Bool {
        switch self {
        case .white, .black, .warmPaper: false
        case .midnightGradient, .sunsetGradient, .oceanGradient: true
        }
    }

    /// Top-left to bottom-right sRGB `(r, g, b)` color endpoints in `0...1`.
    public var colorsRGB: (start: (Double, Double, Double), end: (Double, Double, Double)) {
        switch self {
        case .white:
            ((1.0, 1.0, 1.0), (1.0, 1.0, 1.0))
        case .black:
            ((0.06, 0.06, 0.07), (0.06, 0.06, 0.07))
        case .warmPaper:
            ((0.96, 0.94, 0.89), (0.96, 0.94, 0.89))
        case .midnightGradient:
            ((0.08, 0.10, 0.22), (0.23, 0.16, 0.40))
        case .sunsetGradient:
            ((0.95, 0.36, 0.42), (0.98, 0.70, 0.30))
        case .oceanGradient:
            ((0.07, 0.40, 0.84), (0.10, 0.76, 0.74))
        }
    }
}

public enum CollageExportFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case jpeg
    case heic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    public var isLossy: Bool {
        switch self {
        case .png: false
        case .jpeg, .heic: true
        }
    }
}

public struct CollageOptions: Equatable, Hashable, Sendable {
    public var layout: CollageLayoutStyle
    public var aspect: CollageAspectPreset
    public var background: CollageBackgroundStyle
    public var outerPadding: Int
    public var spacing: Int
    public var cornerRadius: Int
    public var showCaptions: Bool
    public var format: CollageExportFormat
    public var jpegQuality: Double

    public init(
        layout: CollageLayoutStyle = .autoGrid,
        aspect: CollageAspectPreset = .square1x1,
        background: CollageBackgroundStyle = .white,
        outerPadding: Int = 36,
        spacing: Int = 24,
        cornerRadius: Int = 18,
        showCaptions: Bool = false,
        format: CollageExportFormat = .png,
        jpegQuality: Double = 0.90
    ) {
        self.layout = layout
        self.aspect = aspect
        self.background = background
        self.outerPadding = min(max(outerPadding, 0), 120)
        self.spacing = min(max(spacing, 0), 80)
        self.cornerRadius = min(max(cornerRadius, 0), 64)
        self.showCaptions = showCaptions
        self.format = format
        self.jpegQuality = min(max(jpegQuality, 0.5), 1.0)
    }
}

public struct CollageCellFrame: Equatable, Sendable {
    public let imageIndex: Int
    public let rect: CGRect

    public init(imageIndex: Int, rect: CGRect) {
        self.imageIndex = imageIndex
        self.rect = rect
    }
}

public enum PhotoCollageError: LocalizedError, Equatable, Sendable {
    case insufficientImages
    case unreadableImage(String)
    case outputExists(String)
    case renderFailed

    public var errorDescription: String? {
        switch self {
        case .insufficientImages:
            "Add at least 2 photos to create a collage."
        case .unreadableImage(let name):
            "Could not open image \"\(name)\"."
        case .outputExists(let name):
            "A file named \"\(name)\" already exists."
        case .renderFailed:
            "Could not render or save the photo collage."
        }
    }
}

public enum PhotoCollageRenderer: Sendable {
    public static let maxImages = 16

    /// Computes non-overlapping cell frames strictly inside `canvasSize` in top-left canvas coordinates.
    public static func computeLayout(
        imageCount: Int,
        canvasSize: CGSize,
        style: CollageLayoutStyle,
        padding: CGFloat,
        spacing: CGFloat
    ) -> [CollageCellFrame] {
        let count = min(imageCount, maxImages)
        guard count > 0, canvasSize.width > 0, canvasSize.height > 0 else {
            return []
        }

        let maxPadX = max(0, (canvasSize.width - 2) / 2)
        let maxPadY = max(0, (canvasSize.height - 2) / 2)
        let clampedPad = max(0, padding)
        let padX = min(clampedPad, maxPadX).rounded(.down)
        let padY = min(clampedPad, maxPadY).rounded(.down)

        let usableRect = CGRect(
            x: padX,
            y: padY,
            width: max(1, canvasSize.width - padX * 2),
            height: max(1, canvasSize.height - padY * 2)
        )
        let safeSpacing = max(0, spacing)

        if count == 1 {
            return [CollageCellFrame(imageIndex: 0, rect: usableRect)]
        }

        switch style {
        case .sideBySide:
            return layoutSideBySide(count: count, in: usableRect, spacing: safeSpacing)
        case .grid2x2:
            return layoutFixedColumnGrid(count: count, columns: 2, in: usableRect, spacing: safeSpacing)
        case .grid3x3:
            return layoutFixedColumnGrid(count: count, columns: 3, in: usableRect, spacing: safeSpacing)
        case .autoGrid:
            return layoutAutoGrid(count: count, in: usableRect, spacing: safeSpacing)
        case .horizontalStrip:
            return layoutStrip(count: count, horizontal: true, in: usableRect, spacing: safeSpacing)
        case .verticalStrip:
            return layoutStrip(count: count, horizontal: false, in: usableRect, spacing: safeSpacing)
        case .featuredPlusStrip:
            return layoutFeaturedPlusStrip(count: count, in: usableRect, spacing: safeSpacing)
        }
    }

    /// Renders a clean bitmap collage from the supplied upright images and captions.
    public static func render(
        images: [(image: CGImage, caption: String)],
        options: CollageOptions,
        scaleFactor: Double = 1.0
    ) throws -> CGImage {
        guard images.count >= 2 else {
            throw PhotoCollageError.insufficientImages
        }

        let bounded = Array(images.prefix(maxImages))
        let clampedScale = min(max(scaleFactor, 0.05), 2.0)
        let baseSize = options.aspect.pixelSize
        let canvasW = max(1, Int((baseSize.width * CGFloat(clampedScale)).rounded()))
        let canvasH = max(1, Int((baseSize.height * CGFloat(clampedScale)).rounded()))
        let canvasSize = CGSize(width: canvasW, height: canvasH)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: canvasW,
                height: canvasH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else {
            throw PhotoCollageError.renderFailed
        }

        drawBackground(options.background, in: context, canvasSize: canvasSize, colorSpace: colorSpace)

        let scaledPadding = CGFloat(min(max(options.outerPadding, 0), 120)) * CGFloat(clampedScale)
        let scaledSpacing = CGFloat(min(max(options.spacing, 0), 80)) * CGFloat(clampedScale)
        let scaledCornerRadius = CGFloat(min(max(options.cornerRadius, 0), 64)) * CGFloat(clampedScale)

        let cells = computeLayout(
            imageCount: bounded.count,
            canvasSize: canvasSize,
            style: options.layout,
            padding: scaledPadding,
            spacing: scaledSpacing
        )
        guard cells.count == bounded.count else {
            throw PhotoCollageError.renderFailed
        }

        for cell in cells {
            let entry = bounded[cell.imageIndex]
            let cgRect = CGRect(
                x: cell.rect.minX,
                y: CGFloat(canvasH) - cell.rect.maxY,
                width: cell.rect.width,
                height: cell.rect.height
            )
            let clampedRadius = min(scaledCornerRadius, min(cgRect.width, cgRect.height) / 2)
            let clipPath =
                clampedRadius > 0
                ? CGPath(
                    roundedRect: cgRect,
                    cornerWidth: clampedRadius,
                    cornerHeight: clampedRadius,
                    transform: nil
                )
                : CGPath(rect: cgRect, transform: nil)

            context.saveGState()
            context.addPath(clipPath)
            context.clip()
            drawAspectFill(entry.image, in: cgRect, context: context)
            if options.showCaptions {
                drawCaptionPill(
                    entry.caption,
                    in: cgRect,
                    scaleFactor: clampedScale,
                    context: context,
                    colorSpace: colorSpace
                )
            }
            context.restoreGState()
        }

        guard let outputImage = context.makeImage() else {
            throw PhotoCollageError.renderFailed
        }
        return outputImage
    }

    /// Loads upright images from disk, renders a metadata-free collage, and commits atomically to `outputURL`
    /// without overwriting an existing file.
    public static func export(
        urls: [URL],
        outputURL: URL,
        options: CollageOptions
    ) async throws -> URL {
        try Task.checkCancellation()
        guard urls.count >= 2 else {
            throw PhotoCollageError.insufficientImages
        }
        let boundedURLs = Array(urls.prefix(maxImages))
        let worker = Task.detached(priority: .userInitiated) {
            try exportSync(urls: boundedURLs, outputURL: outputURL, options: options)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Loads upright images from disk, renders a metadata-free collage, and commits atomically into `directory`
    /// using a collision-safe filename.
    public static func exportToDirectory(
        urls: [URL],
        directory: URL,
        baseName: String = "Collage",
        options: CollageOptions
    ) async throws -> URL {
        try Task.checkCancellation()
        guard urls.count >= 2 else {
            throw PhotoCollageError.insufficientImages
        }
        let boundedURLs = Array(urls.prefix(maxImages))
        let worker = Task.detached(priority: .userInitiated) {
            try exportToDirectorySync(
                urls: boundedURLs,
                directory: directory,
                baseName: baseName,
                options: options
            )
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Loads an image from disk with EXIF orientation applied via `CGImageSourceCreateThumbnailAtIndex`.
    public static func loadOrientedImage(from url: URL, maxPixelSize: Int? = nil) throws -> CGImage {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let displayName = url.lastPathComponent
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetCount(source) > 0
        else {
            throw PhotoCollageError.unreadableImage(displayName)
        }

        let pixelLimit: Int
        if let maxPixelSize, maxPixelSize > 0 {
            pixelLimit = maxPixelSize
        } else if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
            let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
            let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
            max(width, height) > 0
        {
            pixelLimit = max(width, height)
        } else {
            pixelLimit = 8192
        }

        let thumbnailOptions: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceShouldCacheImmediately as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: pixelLimit,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw PhotoCollageError.unreadableImage(displayName)
        }
        return cgImage
    }

    /// Encodes a rendered `CGImage` into clean PNG data without metadata.
    public static func encodePNG(_ image: CGImage) throws -> Data {
        let mutable = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                mutable,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        else {
            throw PhotoCollageError.renderFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw PhotoCollageError.renderFailed
        }
        return mutable as Data
    }

    // MARK: - Layout Helpers

    private static func layoutSideBySide(
        count: Int,
        in bounds: CGRect,
        spacing: CGFloat
    ) -> [CollageCellFrame] {
        let columns = partition(origin: bounds.minX, span: bounds.width, count: 2, spacing: spacing)
        guard columns.count == 2 else { return [] }

        let leftCount = (count + 1) / 2
        let rightCount = count - leftCount
        let leftRows = partition(origin: bounds.minY, span: bounds.height, count: leftCount, spacing: spacing)
        let rightRows = partition(origin: bounds.minY, span: bounds.height, count: rightCount, spacing: spacing)

        var frames: [CollageCellFrame] = []
        frames.reserveCapacity(count)

        for (index, row) in leftRows.enumerated() {
            frames.append(
                CollageCellFrame(
                    imageIndex: index,
                    rect: CGRect(x: columns[0].start, y: row.start, width: columns[0].length, height: row.length)
                )
            )
        }
        for (offset, row) in rightRows.enumerated() {
            frames.append(
                CollageCellFrame(
                    imageIndex: leftCount + offset,
                    rect: CGRect(x: columns[1].start, y: row.start, width: columns[1].length, height: row.length)
                )
            )
        }
        return frames
    }

    private static func layoutFixedColumnGrid(
        count: Int,
        columns maxColumns: Int,
        in bounds: CGRect,
        spacing: CGFloat
    ) -> [CollageCellFrame] {
        let cols = max(1, min(maxColumns, count))
        let rowCount = (count + cols - 1) / cols
        var rowCounts: [Int] = []
        rowCounts.reserveCapacity(rowCount)
        var remaining = count
        for _ in 0..<rowCount {
            let take = min(cols, remaining)
            rowCounts.append(take)
            remaining -= take
        }
        return layoutRows(rowCounts: rowCounts, startIndex: 0, in: bounds, spacing: spacing)
    }

    private static func layoutAutoGrid(
        count: Int,
        in bounds: CGRect,
        spacing: CGFloat
    ) -> [CollageCellFrame] {
        var bestColumns = 1
        var bestScore = Double.infinity

        for cols in 1...count {
            let rows = (count + cols - 1) / cols
            let cellW = Double(bounds.width) / Double(cols)
            let cellH = Double(bounds.height) / Double(rows)
            guard cellW > 0, cellH > 0 else { continue }
            let aspectPenalty = abs(log(cellW / cellH))
            let emptySlots = Double(cols * rows - count)
            let score = aspectPenalty + 0.15 * emptySlots
            if score < bestScore {
                bestScore = score
                bestColumns = cols
            }
        }

        let rowCount = (count + bestColumns - 1) / bestColumns
        let basePerRow = count / rowCount
        let extraRows = count % rowCount
        let rowCounts = (0..<rowCount).map { row in
            basePerRow + (row < extraRows ? 1 : 0)
        }
        return layoutRows(rowCounts: rowCounts, startIndex: 0, in: bounds, spacing: spacing)
    }

    private static func layoutStrip(
        count: Int,
        horizontal: Bool,
        in bounds: CGRect,
        spacing: CGFloat
    ) -> [CollageCellFrame] {
        var frames: [CollageCellFrame] = []
        frames.reserveCapacity(count)

        if horizontal {
            let cols = partition(origin: bounds.minX, span: bounds.width, count: count, spacing: spacing)
            for (index, col) in cols.enumerated() {
                frames.append(
                    CollageCellFrame(
                        imageIndex: index,
                        rect: CGRect(x: col.start, y: bounds.minY, width: col.length, height: bounds.height)
                    )
                )
            }
        } else {
            let rows = partition(origin: bounds.minY, span: bounds.height, count: count, spacing: spacing)
            for (index, row) in rows.enumerated() {
                frames.append(
                    CollageCellFrame(
                        imageIndex: index,
                        rect: CGRect(x: bounds.minX, y: row.start, width: bounds.width, height: row.length)
                    )
                )
            }
        }
        return frames
    }

    private static func layoutFeaturedPlusStrip(
        count: Int,
        in bounds: CGRect,
        spacing: CGFloat
    ) -> [CollageCellFrame] {
        let restCount = count - 1
        let heroRatio: CGFloat = 0.62

        if bounds.width > bounds.height {
            let gap = bounds.width >= 2 ? min(spacing, bounds.width - 2) : 0
            let usable = max(0, bounds.width - gap)
            let heroWidth =
                usable >= 2
                ? max(1, min(usable - 1, (usable * heroRatio).rounded(.down)))
                : usable * heroRatio
            let stripStartX = bounds.minX + heroWidth + gap
            let stripWidth = max(0, bounds.maxX - stripStartX)
            let heroRect = CGRect(x: bounds.minX, y: bounds.minY, width: heroWidth, height: bounds.height)
            let stripRect = CGRect(x: stripStartX, y: bounds.minY, width: stripWidth, height: bounds.height)

            var frames = [CollageCellFrame(imageIndex: 0, rect: heroRect)]
            if restCount <= 5 {
                let rows = partition(
                    origin: stripRect.minY,
                    span: stripRect.height,
                    count: restCount,
                    spacing: spacing
                )
                for (offset, row) in rows.enumerated() {
                    frames.append(
                        CollageCellFrame(
                            imageIndex: 1 + offset,
                            rect: CGRect(
                                x: stripRect.minX,
                                y: row.start,
                                width: stripRect.width,
                                height: row.length
                            )
                        )
                    )
                }
            } else {
                let cols = partition(
                    origin: stripRect.minX,
                    span: stripRect.width,
                    count: 2,
                    spacing: spacing
                )
                guard cols.count == 2 else { return frames }
                let col1Count = (restCount + 1) / 2
                let col2Count = restCount - col1Count
                let col1Rows = partition(
                    origin: stripRect.minY,
                    span: stripRect.height,
                    count: col1Count,
                    spacing: spacing
                )
                let col2Rows = partition(
                    origin: stripRect.minY,
                    span: stripRect.height,
                    count: col2Count,
                    spacing: spacing
                )
                for (offset, row) in col1Rows.enumerated() {
                    frames.append(
                        CollageCellFrame(
                            imageIndex: 1 + offset,
                            rect: CGRect(
                                x: cols[0].start,
                                y: row.start,
                                width: cols[0].length,
                                height: row.length
                            )
                        )
                    )
                }
                for (offset, row) in col2Rows.enumerated() {
                    frames.append(
                        CollageCellFrame(
                            imageIndex: 1 + col1Count + offset,
                            rect: CGRect(
                                x: cols[1].start,
                                y: row.start,
                                width: cols[1].length,
                                height: row.length
                            )
                        )
                    )
                }
            }
            return frames
        } else {
            let gap = bounds.height >= 2 ? min(spacing, bounds.height - 2) : 0
            let usable = max(0, bounds.height - gap)
            let heroHeight =
                usable >= 2
                ? max(1, min(usable - 1, (usable * heroRatio).rounded(.down)))
                : usable * heroRatio
            let stripTop = bounds.minY + heroHeight + gap
            let stripHeight = max(0, bounds.maxY - stripTop)
            let heroRect = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: heroHeight)
            let stripRect = CGRect(x: bounds.minX, y: stripTop, width: bounds.width, height: stripHeight)

            var frames = [CollageCellFrame(imageIndex: 0, rect: heroRect)]
            if restCount <= 5 {
                let cols = partition(
                    origin: stripRect.minX,
                    span: stripRect.width,
                    count: restCount,
                    spacing: spacing
                )
                for (offset, col) in cols.enumerated() {
                    frames.append(
                        CollageCellFrame(
                            imageIndex: 1 + offset,
                            rect: CGRect(
                                x: col.start,
                                y: stripRect.minY,
                                width: col.length,
                                height: stripRect.height
                            )
                        )
                    )
                }
            } else {
                let topRowCount = (restCount + 1) / 2
                let bottomRowCount = restCount - topRowCount
                let stripFrames = layoutRows(
                    rowCounts: [topRowCount, bottomRowCount],
                    startIndex: 1,
                    in: stripRect,
                    spacing: spacing
                )
                frames.append(contentsOf: stripFrames)
            }
            return frames
        }
    }

    private static func layoutRows(
        rowCounts: [Int],
        startIndex: Int,
        in bounds: CGRect,
        spacing: CGFloat
    ) -> [CollageCellFrame] {
        let rows = partition(origin: bounds.minY, span: bounds.height, count: rowCounts.count, spacing: spacing)
        var frames: [CollageCellFrame] = []
        frames.reserveCapacity(rowCounts.reduce(0, +))
        var nextIndex = startIndex

        for (rowOffset, itemsInRow) in rowCounts.enumerated() {
            guard rowOffset < rows.count else { break }
            let rowSpan = rows[rowOffset]
            let cols = partition(origin: bounds.minX, span: bounds.width, count: itemsInRow, spacing: spacing)
            for col in cols {
                frames.append(
                    CollageCellFrame(
                        imageIndex: nextIndex,
                        rect: CGRect(x: col.start, y: rowSpan.start, width: col.length, height: rowSpan.length)
                    )
                )
                nextIndex += 1
            }
        }
        return frames
    }

    private static func partition(
        origin: CGFloat,
        span: CGFloat,
        count: Int,
        spacing: CGFloat
    ) -> [(start: CGFloat, length: CGFloat)] {
        guard count > 0, span > 0 else { return [] }
        if count == 1 {
            return [(origin, span)]
        }

        let intSpan = Int(span.rounded(.down))
        if intSpan >= count {
            let maxIntGap = max(0, (intSpan - count) / (count - 1))
            let intGap = min(max(0, Int(spacing.rounded(.down))), maxIntGap)
            let available = intSpan - intGap * (count - 1)
            let base = available / count
            let remainder = available % count

            var segments: [(CGFloat, CGFloat)] = []
            segments.reserveCapacity(count)
            var cursor = origin
            for index in 0..<count {
                let length = CGFloat(base + (index < remainder ? 1 : 0))
                segments.append((cursor, length))
                cursor += length + CGFloat(intGap)
            }
            return segments
        }

        let maxGap = max(0, (span - CGFloat(count) * 0.5) / CGFloat(count - 1))
        let gap = min(max(0, spacing), maxGap)
        let cellSpan = (span - gap * CGFloat(count - 1)) / CGFloat(count)
        let limit = origin + span
        var segments: [(CGFloat, CGFloat)] = []
        segments.reserveCapacity(count)
        var cursor = origin
        for index in 0..<count {
            if index == count - 1 {
                segments.append((cursor, max(0, limit - cursor)))
            } else {
                let nextCursor = min(limit, cursor + cellSpan + gap)
                let end = min(nextCursor, cursor + cellSpan)
                segments.append((cursor, max(0, end - cursor)))
                cursor = nextCursor
            }
        }
        return segments
    }

    // MARK: - Drawing Helpers

    private static func drawBackground(
        _ style: CollageBackgroundStyle,
        in context: CGContext,
        canvasSize: CGSize,
        colorSpace: CGColorSpace
    ) {
        let rgb = style.colorsRGB
        let fullRect = CGRect(origin: .zero, size: canvasSize)
        if style.isGradient {
            guard
                let startColor = CGColor(
                    colorSpace: colorSpace,
                    components: [CGFloat(rgb.start.0), CGFloat(rgb.start.1), CGFloat(rgb.start.2), 1]
                ),
                let endColor = CGColor(
                    colorSpace: colorSpace,
                    components: [CGFloat(rgb.end.0), CGFloat(rgb.end.1), CGFloat(rgb.end.2), 1]
                ),
                let gradient = CGGradient(
                    colorsSpace: colorSpace,
                    colors: [startColor, endColor] as CFArray,
                    locations: [0, 1]
                )
            else {
                return
            }
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: canvasSize.height),
                end: CGPoint(x: canvasSize.width, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        } else if let fill = CGColor(
            colorSpace: colorSpace,
            components: [CGFloat(rgb.start.0), CGFloat(rgb.start.1), CGFloat(rgb.start.2), 1]
        ) {
            context.setFillColor(fill)
            context.fill(fullRect)
        }
    }

    private static func drawAspectFill(_ image: CGImage, in rect: CGRect, context: CGContext) {
        let srcW = CGFloat(image.width)
        let srcH = CGFloat(image.height)
        guard srcW > 0, srcH > 0, rect.width > 0, rect.height > 0 else { return }

        let scale = max(rect.width / srcW, rect.height / srcH)
        let drawW = srcW * scale
        let drawH = srcH * scale
        let drawRect = CGRect(
            x: rect.midX - drawW / 2,
            y: rect.midY - drawH / 2,
            width: drawW,
            height: drawH
        )
        context.interpolationQuality = .high
        context.draw(image, in: drawRect)
    }

    private static func drawCaptionPill(
        _ rawCaption: String,
        in cellRect: CGRect,
        scaleFactor: Double,
        context: CGContext,
        colorSpace: CGColorSpace
    ) {
        let caption = rawCaption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !caption.isEmpty, cellRect.width >= 36, cellRect.height >= 28 else { return }

        let scale = CGFloat(scaleFactor)
        let fontSize = max(9, min(28 * scale, min(cellRect.width * 0.09, cellRect.height * 0.14)))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        guard
            let whiteColor = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1]),
            let pillFill = CGColor(colorSpace: colorSpace, components: [0.06, 0.07, 0.09, 0.72])
        else {
            return
        }

        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): whiteColor,
        ]
        let attributed = NSAttributedString(string: caption, attributes: attributes)
        let rawLine = CTLineCreateWithAttributedString(attributed as CFAttributedString)

        let marginX = max(6, min(14 * scale, cellRect.width * 0.06))
        let padX = max(6, fontSize * 0.65)
        let padY = max(3, fontSize * 0.35)
        let maxTextWidth = max(12, cellRect.width - marginX * 2 - padX * 2)

        let naturalWidth = CGFloat(CTLineGetTypographicBounds(rawLine, nil, nil, nil))
        let finalLine: CTLine
        if naturalWidth > maxTextWidth {
            let ellipsis = NSAttributedString(string: "…", attributes: attributes)
            let token = CTLineCreateWithAttributedString(ellipsis as CFAttributedString)
            finalLine = CTLineCreateTruncatedLine(rawLine, Double(maxTextWidth), .end, token) ?? rawLine
        } else {
            finalLine = rawLine
        }

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(finalLine, &ascent, &descent, nil))

        let pillWidth = min(cellRect.width - marginX * 2, ceil(textWidth) + padX * 2)
        let pillHeight = ceil(ascent + descent) + padY * 2
        let marginBottom = max(6, min(14 * scale, cellRect.height * 0.06))
        guard pillWidth > 4, pillHeight > 4, pillHeight + marginBottom < cellRect.height else { return }

        let pillRect = CGRect(
            x: cellRect.midX - pillWidth / 2,
            y: cellRect.minY + marginBottom,
            width: pillWidth,
            height: pillHeight
        )
        let pillPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: pillHeight / 2,
            cornerHeight: pillHeight / 2,
            transform: nil
        )

        context.saveGState()
        context.addPath(pillPath)
        context.setFillColor(pillFill)
        context.fillPath()
        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: pillRect.midX - textWidth / 2,
            y: pillRect.minY + padY + descent
        )
        CTLineDraw(finalLine, context)
        context.restoreGState()
    }

    // MARK: - Export Helpers

    private static func exportSync(
        urls: [URL],
        outputURL: URL,
        options: CollageOptions
    ) throws -> URL {
        try Task.checkCancellation()
        let directory = outputURL.deletingLastPathComponent()
        let accessedOut = directory.startAccessingSecurityScopedResource()
        defer { if accessedOut { directory.stopAccessingSecurityScopedResource() } }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            throw PhotoCollageError.outputExists(outputURL.lastPathComponent)
        }

        let rendered = try loadAndRender(urls: urls, options: options)
        try Task.checkCancellation()

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tempURL = directory.appending(path: ".\(outputURL.lastPathComponent).partial-\(UUID().uuidString)")
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        try writeCleanImage(rendered, to: tempURL, options: options)
        try Task.checkCancellation()

        do {
            try AtomicOutput.moveWithoutReplacing(tempURL, to: outputURL)
            committed = true
            return outputURL
        } catch let posix as POSIXError where posix.code == .EEXIST {
            throw PhotoCollageError.outputExists(outputURL.lastPathComponent)
        } catch {
            throw PhotoCollageError.renderFailed
        }
    }

    private static func exportToDirectorySync(
        urls: [URL],
        directory: URL,
        baseName: String,
        options: CollageOptions
    ) throws -> URL {
        try Task.checkCancellation()
        let accessedOut = directory.startAccessingSecurityScopedResource()
        defer { if accessedOut { directory.stopAccessingSecurityScopedResource() } }

        let rendered = try loadAndRender(urls: urls, options: options)
        try Task.checkCancellation()

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stem = sanitizedBaseName(baseName)
        let ext = options.format.fileExtension
        let tempURL = directory.appending(path: ".\(stem).partial-\(UUID().uuidString).\(ext)")
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        try writeCleanImage(rendered, to: tempURL, options: options)
        try Task.checkCancellation()

        for attempt in 1...10_000 {
            let fileName = attempt == 1 ? "\(stem).\(ext)" : "\(stem)-\(attempt).\(ext)"
            let candidate = directory.appending(path: fileName)
            do {
                try AtomicOutput.moveWithoutReplacing(tempURL, to: candidate)
                committed = true
                return candidate
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw PhotoCollageError.renderFailed
            }
        }
        throw PhotoCollageError.renderFailed
    }

    private static func loadAndRender(urls: [URL], options: CollageOptions) throws -> CGImage {
        let maxEdge = Int(max(options.aspect.pixelSize.width, options.aspect.pixelSize.height))
        var loaded: [(image: CGImage, caption: String)] = []
        loaded.reserveCapacity(urls.count)
        for url in urls {
            try Task.checkCancellation()
            let image = try loadOrientedImage(from: url, maxPixelSize: maxEdge)
            let caption = url.deletingPathExtension().lastPathComponent
            loaded.append((image: image, caption: caption))
        }
        try Task.checkCancellation()
        return try render(images: loaded, options: options, scaleFactor: 1.0)
    }

    private static func writeCleanImage(_ image: CGImage, to tempURL: URL, options: CollageOptions) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                tempURL as CFURL,
                options.format.utType.identifier as CFString,
                1,
                nil
            )
        else {
            throw PhotoCollageError.renderFailed
        }

        var properties: [String: Any] = [:]
        if options.format.isLossy {
            let quality = min(max(options.jpegQuality, 0.5), 1.0)
            properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        }
        let cfProperties: CFDictionary? = properties.isEmpty ? nil : (properties as CFDictionary)
        CGImageDestinationAddImage(destination, image, cfProperties)
        guard CGImageDestinationFinalize(destination) else {
            throw PhotoCollageError.renderFailed
        }

        guard
            let verifySource = CGImageSourceCreateWithURL(tempURL as CFURL, nil),
            CGImageSourceGetCount(verifySource) > 0
        else {
            throw PhotoCollageError.renderFailed
        }
    }

    private static func sanitizedBaseName(_ raw: String) -> String {
        let replaced = raw.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(replaced.drop(while: { $0 == "." }))
        return stripped.isEmpty ? "Collage" : stripped
    }
}
