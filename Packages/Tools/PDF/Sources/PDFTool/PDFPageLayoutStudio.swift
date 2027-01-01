import CoreGraphics
import CoreText
import Foundation
import MediaEngine
import PDFKit

/// Supported N-Up sheet grid arrangements for composing multiple PDF pages per output sheet.
public enum PDFNUpLayout: String, CaseIterable, Identifiable, Sendable {
    case oneUp
    case twoUp
    case fourUp
    case sixUp

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .oneUp:
            "1-Up (Original)"
        case .twoUp:
            "2-Up (Side by Side)"
        case .fourUp:
            "4-Up (2×2 Grid)"
        case .sixUp:
            "6-Up (3×2 Handout)"
        }
    }

    public var columns: Int {
        switch self {
        case .oneUp:
            1
        case .twoUp:
            2
        case .fourUp:
            2
        case .sixUp:
            3
        }
    }

    public var rows: Int {
        switch self {
        case .oneUp:
            1
        case .twoUp:
            1
        case .fourUp:
            2
        case .sixUp:
            2
        }
    }

    public var pagesPerSheet: Int {
        columns * rows
    }

    public var fileSuffix: String {
        switch self {
        case .oneUp:
            "1-Up"
        case .twoUp:
            "2-Up"
        case .fourUp:
            "4-Up"
        case .sixUp:
            "6-Up"
        }
    }
}

/// Output sheet paper size presets expressed in PDF points (72 points per inch).
public enum PDFSheetPaperSize: String, CaseIterable, Identifiable, Sendable {
    case matchSource
    case letter
    case a4

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .matchSource:
            "Match Source"
        case .letter:
            "US Letter"
        case .a4:
            "A4"
        }
    }

    /// Returns paper dimensions in PDF points, swapping width and height when `landscape` is `true`.
    public func dimensions(landscape: Bool) -> CGSize {
        let portrait: CGSize
        switch self {
        case .matchSource, .letter:
            portrait = CGSize(width: 612, height: 792)
        case .a4:
            portrait = CGSize(width: 595, height: 842)
        }
        if landscape {
            return CGSize(width: portrait.height, height: portrait.width)
        }
        return portrait
    }
}

/// Configuration controlling N-Up layout, sheet geometry, white-margin auto-crop, and header/footer stamps.
public struct PDFPageLayoutOptions: Equatable, Hashable, Sendable {
    public static let marginRange: ClosedRange<Double> = 0...72
    public static let gutterRange: ClosedRange<Double> = 0...48
    public static let cropPaddingRange: ClosedRange<Double> = 0...36

    public var nUp: PDFNUpLayout
    public var paperSize: PDFSheetPaperSize
    public var landscape: Bool
    public var marginPoints: Double {
        didSet {
            let clamped = Self.clamp(marginPoints, to: Self.marginRange, fallback: 24)
            if marginPoints != clamped {
                marginPoints = clamped
            }
        }
    }
    public var gutterPoints: Double {
        didSet {
            let clamped = Self.clamp(gutterPoints, to: Self.gutterRange, fallback: 12)
            if gutterPoints != clamped {
                gutterPoints = clamped
            }
        }
    }
    public var drawCellBorders: Bool
    public var autoCropMargins: Bool
    public var cropPaddingPoints: Double {
        didSet {
            let clamped = Self.clamp(cropPaddingPoints, to: Self.cropPaddingRange, fallback: 8)
            if cropPaddingPoints != clamped {
                cropPaddingPoints = clamped
            }
        }
    }
    public var headerText: String
    public var footerText: String

    public init(
        nUp: PDFNUpLayout = .twoUp,
        paperSize: PDFSheetPaperSize = .letter,
        landscape: Bool = true,
        marginPoints: Double = 24,
        gutterPoints: Double = 12,
        drawCellBorders: Bool = true,
        autoCropMargins: Bool = false,
        cropPaddingPoints: Double = 8,
        headerText: String = "",
        footerText: String = ""
    ) {
        self.nUp = nUp
        self.paperSize = paperSize
        self.landscape = landscape
        self.marginPoints = Self.clamp(marginPoints, to: Self.marginRange, fallback: 24)
        self.gutterPoints = Self.clamp(gutterPoints, to: Self.gutterRange, fallback: 12)
        self.drawCellBorders = drawCellBorders
        self.autoCropMargins = autoCropMargins
        self.cropPaddingPoints = Self.clamp(cropPaddingPoints, to: Self.cropPaddingRange, fallback: 8)
        self.headerText = headerText
        self.footerText = footerText
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Read-only inspection summary of a loaded PDF document for the page layout workbench.
public struct PDFPageLayoutInspection: Equatable, Sendable {
    public let sourceURL: URL
    public let fileName: String
    public let pageCount: Int
    public let byteSize: Int64

    public init(
        sourceURL: URL,
        fileName: String,
        pageCount: Int,
        byteSize: Int64
    ) {
        self.sourceURL = sourceURL
        self.fileName = fileName
        self.pageCount = pageCount
        self.byteSize = byteSize
    }
}

/// Verified summary of an exported N-Up / auto-cropped vector PDF.
public struct PDFPageLayoutResult: Equatable, Sendable {
    public let outputURL: URL
    public let inputPageCount: Int
    public let outputSheetCount: Int
    public let byteSize: Int64

    public init(
        outputURL: URL,
        inputPageCount: Int,
        outputSheetCount: Int,
        byteSize: Int64
    ) {
        self.outputURL = outputURL
        self.inputPageCount = inputPageCount
        self.outputSheetCount = outputSheetCount
        self.byteSize = byteSize
    }
}

/// Errors thrown while inspecting, previewing, or composing N-Up PDF layout sheets.
public enum PDFPageLayoutError: LocalizedError, Equatable, Sendable {
    case unreadablePDF
    case encryptedPDF
    case emptyPDF
    case renderFailed
    case outputCollisionLimitReached(String)

    public var errorDescription: String? {
        switch self {
        case .unreadablePDF:
            "Could not open this file as a readable PDF."
        case .encryptedPDF:
            "This PDF is password-protected. Unlock it first before composing a new page layout."
        case .emptyPDF:
            "This PDF has no pages to lay out."
        case .renderFailed:
            "Could not render and verify the composed layout PDF."
        case .outputCollisionLimitReached(let name):
            "Could not find an unused filename for “\(name)”."
        }
    }
}

/// Offline engine for N-Up PDF sheet imposition, white-margin ink auto-cropping, and vector headers/footers.
public enum PDFPageLayoutEngine: Sendable {
    private static let inkThreshold: UInt8 = 248
    private static let maxCropScanDimension: CGFloat = 1024
    private static let stampBandMinimumPoints: CGFloat = 24
    private static let stampFontSize: CGFloat = 9.5
    private static let maxCollisionAttempts = 10_000
    private static let maxFileComponentLength = 80

    /// Inspects `url` through a coordinated read and validates that it is an unlocked, non-empty PDF.
    public static func inspect(url: URL) throws -> PDFPageLayoutInspection {
        try readCoordinated(url) { readable in
            let document = try openUnlockedDocument(at: readable)
            let byteSize = Int64((try? readable.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            return PDFPageLayoutInspection(
                sourceURL: url,
                fileName: url.lastPathComponent,
                pageCount: document.pageCount,
                byteSize: byteSize
            )
        }
    }

    /// Computes how many output sheets are required for `inputPages` placed with `layout`.
    public static func outputSheetCount(inputPages: Int, layout: PDFNUpLayout) -> Int {
        guard inputPages > 0 else { return 0 }
        let perSheet = max(1, layout.pagesPerSheet)
        return (inputPages + perSheet - 1) / perSheet
    }

    /// Computes non-overlapping cell rectangles in top-to-bottom, left-to-right reading order
    /// using PDF bottom-left coordinate space.
    public static func cellRects(
        sheetSize: CGSize,
        layout: PDFNUpLayout,
        margin: CGFloat,
        gutter: CGFloat
    ) -> [CGRect] {
        cellRects(
            sheetSize: sheetSize,
            layout: layout,
            horizontalMargin: margin,
            topMargin: margin,
            bottomMargin: margin,
            gutter: gutter
        )
    }

    /// Substitutes `{title}`, `{page}`, `{total}`, and `{date}` tokens in a header or footer template.
    public static func resolveStampTemplate(
        _ template: String,
        title: String,
        page: Int,
        total: Int,
        dateString: String
    ) -> String {
        template
            .replacingOccurrences(of: "{title}", with: title)
            .replacingOccurrences(of: "{page}", with: String(page))
            .replacingOccurrences(of: "{total}", with: String(total))
            .replacingOccurrences(of: "{date}", with: dateString)
    }

    /// Renders `page` into a lightweight grayscale bitmap at ~72 DPI inside an `autoreleasepool` and finds the tight
    /// bounding box of non-white ink pixels (`< 248`) mapped back to PDF page points with `paddingPoints` clamped
    /// inside the page bounds.
    ///
    /// Safely returns the full page bounds when the page is blank.
    public static func detectContentCropBox(for page: PDFPage, paddingPoints: CGFloat = 8) -> CGRect {
        let baseBounds = effectivePageBounds(for: page)
        guard baseBounds.width > 0, baseBounds.height > 0 else { return baseBounds }

        let safePadding = paddingPoints.isFinite ? max(0, paddingPoints) : 0
        let scanScale = min(1.0, maxCropScanDimension / max(baseBounds.width, baseBounds.height))
        let pixelWidth = max(1, Int((baseBounds.width * scanScale).rounded()))
        let pixelHeight = max(1, Int((baseBounds.height * scanScale).rounded()))
        let scaleX = CGFloat(pixelWidth) / baseBounds.width
        let scaleY = CGFloat(pixelHeight) / baseBounds.height

        return autoreleasepool {
            var pixels = [UInt8](repeating: 255, count: pixelWidth * pixelHeight)
            let colorSpace = CGColorSpaceCreateDeviceGray()

            let rendered: Bool = pixels.withUnsafeMutableBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress,
                    let context = CGContext(
                        data: baseAddress,
                        width: pixelWidth,
                        height: pixelHeight,
                        bitsPerComponent: 8,
                        bytesPerRow: pixelWidth,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.none.rawValue
                    )
                else {
                    return false
                }

                context.setFillColor(gray: 1.0, alpha: 1.0)
                context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
                context.saveGState()
                context.scaleBy(x: scaleX, y: scaleY)
                context.translateBy(x: -baseBounds.minX, y: -baseBounds.minY)
                page.draw(with: .mediaBox, to: context)
                context.restoreGState()
                return true
            }

            guard rendered else { return baseBounds }

            var minCol = pixelWidth
            var maxCol = -1
            var minRow = pixelHeight
            var maxRow = -1

            for row in 0..<pixelHeight {
                let rowOffset = row * pixelWidth
                for col in 0..<pixelWidth where pixels[rowOffset + col] < inkThreshold {
                    if col < minCol { minCol = col }
                    if col > maxCol { maxCol = col }
                    if row < minRow { minRow = row }
                    if row > maxRow { maxRow = row }
                }
            }

            guard maxCol >= minCol, maxRow >= minRow else {
                return baseBounds
            }

            let rawMinX = baseBounds.minX + CGFloat(minCol) / scaleX
            let rawMaxX = baseBounds.minX + CGFloat(maxCol + 1) / scaleX
            let rawMinY = baseBounds.minY + CGFloat(pixelHeight - 1 - maxRow) / scaleY
            let rawMaxY = baseBounds.minY + CGFloat(pixelHeight - minRow) / scaleY

            let mediaBox = page.bounds(for: .mediaBox)
            let clampBox = mediaBox.isEmpty ? baseBounds : baseBounds.intersection(mediaBox)
            let effectiveClamp = clampBox.isEmpty ? baseBounds : clampBox

            let clampedMinX = max(effectiveClamp.minX, rawMinX - safePadding)
            let clampedMaxX = min(effectiveClamp.maxX, rawMaxX + safePadding)
            let clampedMinY = max(effectiveClamp.minY, rawMinY - safePadding)
            let clampedMaxY = min(effectiveClamp.maxY, rawMaxY + safePadding)

            guard clampedMaxX > clampedMinX, clampedMaxY > clampedMinY else {
                return baseBounds
            }

            return CGRect(
                x: clampedMinX,
                y: clampedMinY,
                width: clampedMaxX - clampedMinX,
                height: clampedMaxY - clampedMinY
            )
        }
    }

    /// Renders a live bitmap preview of a single composed N-Up sheet off the main actor.
    @concurrent
    public static func renderPreviewSheet(
        url: URL,
        sheetIndex: Int = 0,
        options: PDFPageLayoutOptions,
        maxDimension: CGFloat = 960
    ) async throws -> CGImage {
        try Task.checkCancellation()

        let pdfData = try readCoordinatedData(url)
        try Task.checkCancellation()

        let document = try openUnlockedDocument(from: pdfData)
        let totalSheets = outputSheetCount(inputPages: document.pageCount, layout: options.nUp)
        guard totalSheets > 0 else {
            throw PDFPageLayoutError.emptyPDF
        }

        let clampedSheet = min(max(0, sheetIndex), totalSheets - 1)
        let sheetSize = resolvedSheetSize(for: options, document: document)
        let safeMaxDim = max(64, maxDimension.isFinite ? maxDimension : 960)
        let longestSide = max(sheetSize.width, sheetSize.height, 1)
        let scale = safeMaxDim / longestSide
        let pixelWidth = max(1, Int((sheetSize.width * scale).rounded()))
        let pixelHeight = max(1, Int((sheetSize.height * scale).rounded()))

        let title = resolvedDocumentTitle(document: document, url: url)
        let dateString = currentDateStamp()

        try Task.checkCancellation()

        let image: CGImage? = autoreleasepool {
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil,
                    width: pixelWidth,
                    height: pixelHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else {
                return nil
            }

            context.interpolationQuality = .high
            context.scaleBy(
                x: CGFloat(pixelWidth) / sheetSize.width,
                y: CGFloat(pixelHeight) / sheetSize.height
            )

            drawSheet(
                sheetIndex: clampedSheet,
                totalSheets: totalSheets,
                sheetSize: sheetSize,
                document: document,
                options: options,
                title: title,
                dateString: dateString,
                in: context
            )

            return context.makeImage()
        }

        guard let image else {
            throw PDFPageLayoutError.renderFailed
        }
        return image
    }

    /// Composes a clean vector PDF according to `options`, writes to a hidden sibling `.partial-` file,
    /// verifies the resulting sheet count, and atomically commits without overwriting existing files.
    @concurrent
    public static func process(
        url: URL,
        options: PDFPageLayoutOptions,
        outputDirectory: URL,
        onProgress: (@Sendable (Int, Int) async -> Void)? = nil
    ) async throws -> PDFPageLayoutResult {
        try Task.checkCancellation()

        let outAccess = outputDirectory.startAccessingSecurityScopedResource()
        defer { if outAccess { outputDirectory.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let pdfData = try readCoordinatedData(url)
        try Task.checkCancellation()

        let document = try openUnlockedDocument(from: pdfData)
        let inputPageCount = document.pageCount
        let totalSheets = outputSheetCount(inputPages: inputPageCount, layout: options.nUp)
        guard totalSheets > 0 else {
            throw PDFPageLayoutError.emptyPDF
        }

        let sheetSize = resolvedSheetSize(for: options, document: document)
        let title = resolvedDocumentTitle(document: document, url: url)
        let dateString = currentDateStamp()

        let sourceStem = sanitizeFileComponent(
            url.deletingPathExtension().lastPathComponent,
            fallback: "Document"
        )
        let outputStem = "\(sourceStem) (\(options.nUp.fileSuffix))"
        let preferredURL = outputDirectory.appending(path: "\(outputStem).pdf")
        let partialURL = outputDirectory.appending(
            path: ".\(outputStem).partial-\(UUID().uuidString).pdf"
        )
        defer { try? FileManager.default.removeItem(at: partialURL) }

        var initialMediaBox = CGRect(origin: .zero, size: sheetSize)
        let auxInfo: [CFString: Any] = [
            kCGPDFContextTitle: title
        ]
        guard let pdfContext = CGContext(partialURL as CFURL, mediaBox: &initialMediaBox, auxInfo as CFDictionary)
        else {
            throw PDFPageLayoutError.renderFailed
        }

        for sheetIndex in 0..<totalSheets {
            try Task.checkCancellation()
            autoreleasepool {
                var pageBox = CGRect(origin: .zero, size: sheetSize)
                let boxData = Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size) as CFData
                let pageInfo: [CFString: Any] = [kCGPDFContextMediaBox: boxData]
                pdfContext.beginPDFPage(pageInfo as CFDictionary)
                drawSheet(
                    sheetIndex: sheetIndex,
                    totalSheets: totalSheets,
                    sheetSize: sheetSize,
                    document: document,
                    options: options,
                    title: title,
                    dateString: dateString,
                    in: pdfContext
                )
                pdfContext.endPDFPage()
            }
            if let onProgress {
                await onProgress(sheetIndex + 1, totalSheets)
            }
        }
        pdfContext.closePDF()

        try Task.checkCancellation()

        guard let verified = PDFDocument(url: partialURL), verified.pageCount == totalSheets else {
            throw PDFPageLayoutError.renderFailed
        }

        let finalURL = try moveAtomicallyWithUniqueName(partialURL: partialURL, preferredURL: preferredURL)
        let byteSize = Int64((try? finalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)

        return PDFPageLayoutResult(
            outputURL: finalURL,
            inputPageCount: inputPageCount,
            outputSheetCount: totalSheets,
            byteSize: byteSize
        )
    }

    // MARK: Sheet Composition & Geometry

    private static func cellRects(
        sheetSize: CGSize,
        layout: PDFNUpLayout,
        horizontalMargin: CGFloat,
        topMargin: CGFloat,
        bottomMargin: CGFloat,
        gutter: CGFloat
    ) -> [CGRect] {
        guard sheetSize.width > 0, sheetSize.height > 0 else { return [] }

        let cols = max(1, layout.columns)
        let rows = max(1, layout.rows)

        let rawHorizontalMargin = max(0, horizontalMargin)
        let rawTopMargin = max(0, topMargin)
        let rawBottomMargin = max(0, bottomMargin)
        let rawGutter = max(0, gutter)

        let maxHorizontalMargin = sheetSize.width * 0.35
        let safeHorizontalMargin = min(rawHorizontalMargin, maxHorizontalMargin)

        let verticalMarginSum = rawTopMargin + rawBottomMargin
        let safeTopMargin: CGFloat
        let safeBottomMargin: CGFloat
        if verticalMarginSum > sheetSize.height * 0.7, verticalMarginSum > 0 {
            let ratio = (sheetSize.height * 0.7) / verticalMarginSum
            safeTopMargin = rawTopMargin * ratio
            safeBottomMargin = rawBottomMargin * ratio
        } else {
            safeTopMargin = rawTopMargin
            safeBottomMargin = rawBottomMargin
        }

        let usableWidth = max(1, sheetSize.width - 2 * safeHorizontalMargin)
        let usableHeight = max(1, sheetSize.height - safeTopMargin - safeBottomMargin)

        let maxColGutter = cols > 1 ? (usableWidth * 0.5) / CGFloat(cols - 1) : 0
        let maxRowGutter = rows > 1 ? (usableHeight * 0.5) / CGFloat(rows - 1) : 0
        let colGutter = cols > 1 ? min(rawGutter, maxColGutter) : 0
        let rowGutter = rows > 1 ? min(rawGutter, maxRowGutter) : 0

        let cellWidth = (usableWidth - CGFloat(cols - 1) * colGutter) / CGFloat(cols)
        let cellHeight = (usableHeight - CGFloat(rows - 1) * rowGutter) / CGFloat(rows)
        guard cellWidth > 0, cellHeight > 0 else { return [] }

        var rects: [CGRect] = []
        rects.reserveCapacity(cols * rows)

        for row in 0..<rows {
            let y =
                sheetSize.height
                - safeTopMargin
                - CGFloat(row + 1) * cellHeight
                - CGFloat(row) * rowGutter
            for col in 0..<cols {
                let x = safeHorizontalMargin + CGFloat(col) * (cellWidth + colGutter)
                rects.append(CGRect(x: x, y: y, width: cellWidth, height: cellHeight))
            }
        }
        return rects
    }

    private static func drawSheet(
        sheetIndex: Int,
        totalSheets: Int,
        sheetSize: CGSize,
        document: PDFDocument,
        options: PDFPageLayoutOptions,
        title: String,
        dateString: String,
        in context: CGContext
    ) {
        let sheetRect = CGRect(origin: .zero, size: sheetSize)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(sheetRect)

        let resolvedHeader = resolveStampTemplate(
            options.headerText,
            title: title,
            page: sheetIndex + 1,
            total: totalSheets,
            dateString: dateString
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedFooter = resolveStampTemplate(
            options.footerText,
            title: title,
            page: sheetIndex + 1,
            total: totalSheets,
            dateString: dateString
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)

        let baseMargin = CGFloat(options.marginPoints)
        let topMargin = resolvedHeader.isEmpty ? baseMargin : max(baseMargin, stampBandMinimumPoints)
        let bottomMargin = resolvedFooter.isEmpty ? baseMargin : max(baseMargin, stampBandMinimumPoints)

        let cells = cellRects(
            sheetSize: sheetSize,
            layout: options.nUp,
            horizontalMargin: baseMargin,
            topMargin: topMargin,
            bottomMargin: bottomMargin,
            gutter: CGFloat(options.gutterPoints)
        )

        let startPage = sheetIndex * options.nUp.pagesPerSheet
        let borderColor = CGColor(red: 0.74, green: 0.74, blue: 0.78, alpha: 1)

        for (slotIndex, cellRect) in cells.enumerated() {
            let pageIndex = startPage + slotIndex
            guard pageIndex < document.pageCount, let page = document.page(at: pageIndex) else {
                continue
            }

            let sourceRect: CGRect
            if options.autoCropMargins {
                sourceRect = detectContentCropBox(
                    for: page,
                    paddingPoints: CGFloat(options.cropPaddingPoints)
                )
            } else {
                sourceRect = effectivePageBounds(for: page)
            }

            drawPage(page, sourceRect: sourceRect, aspectFitIn: cellRect, context: context)

            if options.drawCellBorders {
                context.saveGState()
                context.setStrokeColor(borderColor)
                context.setLineWidth(0.5)
                context.stroke(cellRect.insetBy(dx: 0.25, dy: 0.25))
                context.restoreGState()
            }
        }

        let sideInset = max(baseMargin, 16)
        if !resolvedHeader.isEmpty {
            let band = CGRect(
                x: sideInset,
                y: sheetSize.height - topMargin,
                width: max(1, sheetSize.width - 2 * sideInset),
                height: topMargin
            )
            drawCenteredStamp(resolvedHeader, in: band, context: context)
        }

        if !resolvedFooter.isEmpty {
            let band = CGRect(
                x: sideInset,
                y: 0,
                width: max(1, sheetSize.width - 2 * sideInset),
                height: bottomMargin
            )
            drawCenteredStamp(resolvedFooter, in: band, context: context)
        }
    }

    private static func drawPage(
        _ page: PDFPage,
        sourceRect: CGRect,
        aspectFitIn cellRect: CGRect,
        context: CGContext
    ) {
        guard sourceRect.width > 0, sourceRect.height > 0, cellRect.width > 0, cellRect.height > 0 else {
            return
        }

        let normalizedRotation = ((page.rotation % 360) + 360) % 360
        let swapsAxes = normalizedRotation == 90 || normalizedRotation == 270
        let visualWidth = swapsAxes ? sourceRect.height : sourceRect.width
        let visualHeight = swapsAxes ? sourceRect.width : sourceRect.height
        guard visualWidth > 0, visualHeight > 0 else { return }

        let scale = min(cellRect.width / visualWidth, cellRect.height / visualHeight)
        let drawWidth = visualWidth * scale
        let drawHeight = visualHeight * scale
        let destRect = CGRect(
            x: cellRect.midX - drawWidth / 2,
            y: cellRect.midY - drawHeight / 2,
            width: drawWidth,
            height: drawHeight
        )

        context.saveGState()
        context.clip(to: destRect)
        context.translateBy(x: destRect.midX, y: destRect.midY)
        if normalizedRotation != 0 {
            context.rotate(by: -CGFloat(normalizedRotation) * .pi / 180.0)
        }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -sourceRect.midX, y: -sourceRect.midY)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()
    }

    private static func drawCenteredStamp(_ text: String, in band: CGRect, context: CGContext) {
        guard band.width > 4, band.height > 4 else { return }

        let font = CTFontCreateWithName("Helvetica" as CFString, stampFontSize, nil)
        let color = CGColor(red: 0.30, green: 0.30, blue: 0.34, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]

        let rawLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let rawWidth = CTLineGetTypographicBounds(rawLine, &ascent, &descent, nil)

        let drawLine: CTLine
        let drawWidth: CGFloat
        if rawWidth > Double(band.width) {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            drawLine = CTLineCreateTruncatedLine(rawLine, Double(band.width), .end, ellipsis) ?? rawLine
            drawWidth = CGFloat(CTLineGetTypographicBounds(drawLine, &ascent, &descent, nil))
        } else {
            drawLine = rawLine
            drawWidth = CGFloat(rawWidth)
        }

        let x = band.midX - drawWidth / 2
        let y = band.midY - (ascent - descent) / 2

        context.saveGState()
        context.clip(to: band)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(drawLine, context)
        context.restoreGState()
    }

    // MARK: Document & File Helpers

    private static func resolvedSheetSize(for options: PDFPageLayoutOptions, document: PDFDocument) -> CGSize {
        guard options.paperSize == .matchSource, let firstPage = document.page(at: 0) else {
            return options.paperSize.dimensions(landscape: options.landscape)
        }

        let bounds = effectivePageBounds(for: firstPage)
        guard bounds.width > 1, bounds.height > 1 else {
            return options.paperSize.dimensions(landscape: options.landscape)
        }

        let normalizedRotation = ((firstPage.rotation % 360) + 360) % 360
        let swapsAxes = normalizedRotation == 90 || normalizedRotation == 270
        let visualSize =
            swapsAxes
            ? CGSize(width: bounds.height, height: bounds.width)
            : bounds.size

        if options.nUp == .oneUp {
            return visualSize
        }

        let longSide = max(visualSize.width, visualSize.height)
        let shortSide = min(visualSize.width, visualSize.height)
        if options.landscape {
            return CGSize(width: longSide, height: shortSide)
        }
        return CGSize(width: shortSide, height: longSide)
    }

    private static func effectivePageBounds(for page: PDFPage) -> CGRect {
        let mediaBox = page.bounds(for: .mediaBox)
        let cropBox = page.bounds(for: .cropBox)
        if !cropBox.isEmpty, !mediaBox.isEmpty {
            let intersection = cropBox.intersection(mediaBox)
            if !intersection.isEmpty {
                return intersection
            }
        }
        if !mediaBox.isEmpty {
            return mediaBox
        }
        if !cropBox.isEmpty {
            return cropBox
        }
        return CGRect(x: 0, y: 0, width: 612, height: 792)
    }

    private static func resolvedDocumentTitle(document: PDFDocument, url: URL) -> String {
        if let rawTitle = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String {
            let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return url.deletingPathExtension().lastPathComponent
    }

    private static func currentDateStamp() -> String {
        Date.now.formatted(date: .abbreviated, time: .omitted)
    }

    private static func openUnlockedDocument(at url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw PDFPageLayoutError.unreadablePDF
        }
        return try validateUnlockedDocument(document)
    }

    private static func openUnlockedDocument(from data: Data) throws -> PDFDocument {
        guard let document = PDFDocument(data: data) else {
            throw PDFPageLayoutError.unreadablePDF
        }
        return try validateUnlockedDocument(document)
    }

    private static func validateUnlockedDocument(_ document: PDFDocument) throws -> PDFDocument {
        if document.isLocked {
            throw PDFPageLayoutError.encryptedPDF
        }
        guard document.pageCount > 0 else {
            throw PDFPageLayoutError.emptyPDF
        }
        return document
    }

    private static func readCoordinatedData(_ url: URL) throws -> Data {
        try readCoordinated(url) { readable in
            do {
                return try Data(contentsOf: readable, options: .mappedIfSafe)
            } catch {
                throw PDFPageLayoutError.unreadablePDF
            }
        }
    }

    private static func readCoordinated<Value>(_ url: URL, _ body: (URL) throws -> Value) throws -> Value {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PDFPageLayoutError.unreadablePDF
        }
        var coordinationError: NSError?
        var outcome: Result<Value, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            outcome = Result { try body(readable) }
        }
        if let coordinationError {
            throw coordinationError
        }
        guard let outcome else {
            throw PDFPageLayoutError.unreadablePDF
        }
        return try outcome.get()
    }

    private static func moveAtomicallyWithUniqueName(partialURL: URL, preferredURL: URL) throws -> URL {
        let directory = preferredURL.deletingLastPathComponent()
        let stem = preferredURL.deletingPathExtension().lastPathComponent
        let fileExtension = preferredURL.pathExtension.isEmpty ? "pdf" : preferredURL.pathExtension

        for attempt in 1...maxCollisionAttempts {
            try Task.checkCancellation()
            let candidateName =
                attempt == 1
                ? "\(stem).\(fileExtension)"
                : "\(stem)-\(attempt).\(fileExtension)"
            let candidateURL = directory.appending(path: candidateName)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: candidateURL)
                return candidateURL
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw PDFPageLayoutError.renderFailed
            }
        }

        throw PDFPageLayoutError.outputCollisionLimitReached(preferredURL.lastPathComponent)
    }

    private static func sanitizeFileComponent(_ raw: String, fallback: String) -> String {
        let forbidden: Set<Unicode.Scalar> = ["/", ":", "\\", "|", "*", "?", "\"", "<", ">"]
        let mapped = String(
            String.UnicodeScalarView(
                raw.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
                    if forbidden.contains(scalar) {
                        return "-"
                    }
                    if scalar == "\0" || scalar.properties.generalCategory == .control {
                        return nil
                    }
                    return scalar
                }
            )
        )
        let collapsed = mapped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let startTrimmed = collapsed.drop { $0 == "." || $0.isWhitespace }
        let trimmed = String(startTrimmed.reversed().drop { $0.isWhitespace }.reversed())
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            return fallback
        }
        if trimmed.count > maxFileComponentLength {
            let truncated = String(trimmed.prefix(maxFileComponentLength))
            let cleanTruncated = String(truncated.reversed().drop { $0.isWhitespace }.reversed())
            return cleanTruncated.isEmpty ? fallback : cleanTruncated
        }
        return trimmed
    }
}
