import CoreGraphics
import CoreText
import Darwin
import Foundation
import PDFKit
import UniformTypeIdentifiers

#if canImport(AppKit)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

// MARK: - Flatten Complex PDFs

enum PDFFlattener {
    /// Renders a document with interactive forms, comments, links, bookmarks or attachments into clean static
    /// pages so downstream operations can run safely without silent surprises.
    static func flatten(
        _ document: PDFDocument,
        checkpoint: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> PDFDocument {
        guard document.pageCount > 0 else { throw PDFError.invalidInput }
        let temp = URL.temporaryDirectory.appending(path: ".\(UUID().uuidString).flattened.pdf")
        defer { try? FileManager.default.removeItem(at: temp) }

        let auxInfo = PDFMetadataBridge.cgContextAuxiliaryInfo(from: document.documentAttributes)
        var firstMediaBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(temp as CFURL, mediaBox: &firstMediaBox, auxInfo as CFDictionary?) else {
            throw PDFError.write
        }

        var rotations: [Int] = []
        for index in 0..<document.pageCount {
            try checkpoint()
            guard let page = document.page(at: index) else { throw PDFError.invalidInput }
            rotations.append(page.rotation)
            var box = page.bounds(for: .mediaBox)
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size) as CFData
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            page.draw(with: .mediaBox, to: context)
            context.endPDFPage()
        }
        context.closePDF()

        guard let flattened = PDFDocument(url: temp), flattened.pageCount == document.pageCount else {
            throw PDFError.verification("flattened page count")
        }
        for index in 0..<rotations.count where rotations[index] != 0 {
            flattened.page(at: index)?.rotation = rotations[index]
        }
        flattened.documentAttributes = document.documentAttributes
        return flattened
    }
}

// MARK: - Page Numbers & Bates Stamp

public enum PDFPageNumberStyle: String, CaseIterable, Identifiable, Sendable {
    case numberOnly
    case pageOfTotal
    case bates

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .numberOnly: "1, 2, 3"
        case .pageOfTotal: "Page 1 of N"
        case .bates: "Bates Stamp"
        }
    }
}

public enum PDFPageNumberPosition: String, CaseIterable, Identifiable, Sendable {
    case bottomCenter, bottomRight, bottomLeft, topRight, topCenter, topLeft

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .bottomCenter: "Bottom Center"
        case .bottomRight: "Bottom Right"
        case .bottomLeft: "Bottom Left"
        case .topRight: "Top Right"
        case .topCenter: "Top Center"
        case .topLeft: "Top Left"
        }
    }
}

public struct PDFPageNumberOptions: Sendable, Equatable {
    public var style: PDFPageNumberStyle
    public var position: PDFPageNumberPosition
    public var startNumber: Int
    public var batesPrefix: String
    public var batesDigits: Int
    public var fontSize: CGFloat
    public var color: PDFWatermarkColor

    public init(
        style: PDFPageNumberStyle = .pageOfTotal,
        position: PDFPageNumberPosition = .bottomCenter,
        startNumber: Int = 1,
        batesPrefix: String = "DOC-",
        batesDigits: Int = 4,
        fontSize: CGFloat = 11,
        color: PDFWatermarkColor = .gray
    ) {
        self.style = style
        self.position = position
        self.startNumber = max(0, startNumber)
        self.batesPrefix = batesPrefix
        self.batesDigits = max(1, min(8, batesDigits))
        self.fontSize = fontSize
        self.color = color
    }

    func formattedLabel(pageIndex: Int, totalPages: Int) -> String {
        let number = startNumber + pageIndex
        switch style {
        case .numberOnly:
            return "\(number)"
        case .pageOfTotal:
            let totalDisplay = startNumber + totalPages - 1
            return "Page \(number) of \(totalDisplay)"
        case .bates:
            let padded = String(format: "%0\(batesDigits)d", number)
            return "\(batesPrefix)\(padded)"
        }
    }
}

enum PDFPageNumberer {
    static func apply(
        document: PDFDocument,
        output: URL,
        options: PDFPageNumberOptions,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
        let total = document.pageCount
        guard total > 0 else { throw PDFError.invalidInput }

        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).numbers.partial.pdf")
        defer { try? FileManager.default.removeItem(at: partial) }

        progress(PDFProgress(completed: 0, total: total))
        let auxInfo = PDFMetadataBridge.cgContextAuxiliaryInfo(from: document.documentAttributes)
        var firstMediaBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(partial as CFURL, mediaBox: &firstMediaBox, auxInfo as CFDictionary?) else {
            throw PDFError.write
        }

        let font = CTFontCreateWithName("Helvetica" as CFString, max(8, options.fontSize), nil)
        let margin: CGFloat = 28

        for index in 0..<total {
            try checkpoint()
            guard let page = document.page(at: index) else { throw PDFError.invalidInput }
            var box = page.bounds(for: .mediaBox)
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size) as CFData
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            page.draw(with: .mediaBox, to: context)

            let text = options.formattedLabel(pageIndex: index, totalPages: total)
            let attr = NSAttributedString(
                string: text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): options.color.cgColor,
                ])
            let line = CTLineCreateWithAttributedString(attr)
            let textBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

            let origin = labelOrigin(box: box, textSize: textBounds.size, margin: margin, position: options.position)
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = origin
            CTLineDraw(line, context)
            context.restoreGState()

            context.endPDFPage()
            progress(PDFProgress(completed: index + 1, total: total))
        }
        context.closePDF()

        try finalizeRenderedPDF(partial: partial, expected: document, output: output)
    }

    private static func labelOrigin(
        box: CGRect,
        textSize: CGSize,
        margin: CGFloat,
        position: PDFPageNumberPosition
    ) -> CGPoint {
        let x: CGFloat =
            switch position {
            case .bottomLeft, .topLeft: box.minX + margin
            case .bottomCenter, .topCenter: box.midX - textSize.width / 2
            case .bottomRight, .topRight: box.maxX - margin - textSize.width
            }
        let y: CGFloat =
            switch position {
            case .bottomLeft, .bottomCenter, .bottomRight: box.minY + margin
            case .topLeft, .topCenter, .topRight: box.maxY - margin - textSize.height
            }
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Sign & Stamp

public struct PDFNormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
    }
}

public enum PDFStampPlacement: String, CaseIterable, Identifiable, Sendable {
    case bottomRight, bottomCenter, bottomLeft, topRight, topLeft

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .bottomRight: "Bottom Right"
        case .bottomCenter: "Bottom Center"
        case .bottomLeft: "Bottom Left"
        case .topRight: "Top Right"
        case .topLeft: "Top Left"
        }
    }
}

public enum PDFStampPageScope: String, CaseIterable, Identifiable, Sendable {
    case lastPage, firstPage, allPages

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .lastPage: "Last Page"
        case .firstPage: "First Page"
        case .allPages: "All Pages"
        }
    }

    func includes(pageIndex: Int, totalPages: Int) -> Bool {
        switch self {
        case .lastPage: pageIndex == totalPages - 1
        case .firstPage: pageIndex == 0
        case .allPages: true
        }
    }
}

public struct PDFSignOptions: Sendable, Equatable {
    public var strokes: [[PDFNormalizedPoint]]
    public var typedSignature: String
    public var stampLabel: String
    public var includeDate: Bool
    public var dateText: String
    public var placement: PDFStampPlacement
    public var pageScope: PDFStampPageScope
    public var scale: Double
    public var flattenToStatic: Bool

    public init(
        strokes: [[PDFNormalizedPoint]] = [],
        typedSignature: String = "",
        stampLabel: String = "",
        includeDate: Bool = true,
        dateText: String = PDFSignOptions.defaultDateString(),
        placement: PDFStampPlacement = .bottomRight,
        pageScope: PDFStampPageScope = .lastPage,
        scale: Double = 1.0,
        flattenToStatic: Bool = true
    ) {
        self.strokes = strokes
        self.typedSignature = typedSignature
        self.stampLabel = stampLabel
        self.includeDate = includeDate
        self.dateText = dateText
        self.placement = placement
        self.pageScope = pageScope
        self.scale = max(0.5, min(2.0, scale))
        self.flattenToStatic = flattenToStatic
    }

    public var hasSignatureContent: Bool {
        let hasStrokes = strokes.contains { $0.count >= 2 }
        let hasTyped = !typedSignature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasLabel = !stampLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasStrokes || hasTyped || hasLabel
    }

    public static func defaultDateString() -> String {
        Date.now.formatted(date: .abbreviated, time: .omitted)
    }
}

/// Local-only storage for a reusable signature so nothing ever leaves the device or syncs over iCloud.
public final class PDFSignatureStore: @unchecked Sendable {
    private enum Keys {
        static let strokes = "pdf.localSignature.strokes"
        static let typed = "pdf.localSignature.typed"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadStrokes() -> [[PDFNormalizedPoint]] {
        guard let data = defaults.data(forKey: Keys.strokes) else { return [] }
        return (try? JSONDecoder().decode([[PDFNormalizedPoint]].self, from: data)) ?? []
    }

    public func saveStrokes(_ strokes: [[PDFNormalizedPoint]]) {
        if strokes.isEmpty {
            defaults.removeObject(forKey: Keys.strokes)
        } else if let data = try? JSONEncoder().encode(strokes) {
            defaults.set(data, forKey: Keys.strokes)
        }
    }

    public func loadTypedSignature() -> String {
        defaults.string(forKey: Keys.typed) ?? ""
    }

    public func saveTypedSignature(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: Keys.typed)
        } else {
            defaults.set(trimmed, forKey: Keys.typed)
        }
    }

    public func clear() {
        defaults.removeObject(forKey: Keys.strokes)
        defaults.removeObject(forKey: Keys.typed)
    }
}

enum PDFSigner {
    static func apply(
        document: PDFDocument,
        output: URL,
        options: PDFSignOptions,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
        guard options.hasSignatureContent, document.pageCount > 0 else {
            throw PDFError.invalidInput
        }
        let total = document.pageCount
        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).signed.partial.pdf")
        defer { try? FileManager.default.removeItem(at: partial) }

        progress(PDFProgress(completed: 0, total: total))
        let auxInfo = PDFMetadataBridge.cgContextAuxiliaryInfo(from: document.documentAttributes)
        var firstMediaBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(partial as CFURL, mediaBox: &firstMediaBox, auxInfo as CFDictionary?) else {
            throw PDFError.write
        }

        for index in 0..<total {
            try checkpoint()
            guard let page = document.page(at: index) else { throw PDFError.invalidInput }
            var box = page.bounds(for: .mediaBox)
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size) as CFData
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            page.draw(with: .mediaBox, to: context)

            if options.pageScope.includes(pageIndex: index, totalPages: total) {
                drawStamp(options: options, in: box, context: context)
            }

            context.endPDFPage()
            progress(PDFProgress(completed: index + 1, total: total))
        }
        context.closePDF()

        try finalizeRenderedPDF(partial: partial, expected: document, output: output)
    }

    private static func drawStamp(options: PDFSignOptions, in box: CGRect, context: CGContext) {
        let baseWidth = min(max(box.width * 0.28 * CGFloat(options.scale), 110), box.width * 0.65)
        let signatureHeight = baseWidth * 0.36
        let captionHeight: CGFloat = (options.includeDate || !options.stampLabel.isEmpty) ? 18 : 0
        let totalHeight = signatureHeight + captionHeight
        let margin: CGFloat = 28

        let stampX: CGFloat =
            switch options.placement {
            case .bottomLeft, .topLeft: box.minX + margin
            case .bottomCenter: box.midX - baseWidth / 2
            case .bottomRight, .topRight: box.maxX - margin - baseWidth
            }
        let stampY: CGFloat =
            switch options.placement {
            case .bottomLeft, .bottomCenter, .bottomRight: box.minY + margin
            case .topLeft, .topRight: box.maxY - margin - totalHeight
            }
        let stampRect = CGRect(x: stampX, y: stampY, width: baseWidth, height: totalHeight)
        let inkRect = CGRect(
            x: stampRect.minX,
            y: stampRect.minY + captionHeight,
            width: stampRect.width,
            height: signatureHeight
        )

        context.saveGState()
        let inkColor = CGColor(red: 0.08, green: 0.14, blue: 0.34, alpha: 0.95)
        context.setStrokeColor(inkColor)
        context.setLineWidth(max(1.6, 2.2 * CGFloat(options.scale)))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let validStrokes = options.strokes.filter { $0.count >= 2 }
        if !validStrokes.isEmpty {
            for stroke in validStrokes {
                guard let first = stroke.first else { continue }
                context.beginPath()
                // Flip Y from SwiftUI top-left normalized coords to CoreGraphics bottom-left PDF coords.
                context.move(
                    to: CGPoint(
                        x: inkRect.minX + CGFloat(first.x) * inkRect.width,
                        y: inkRect.minY + CGFloat(1.0 - first.y) * inkRect.height
                    ))
                for point in stroke.dropFirst() {
                    context.addLine(
                        to: CGPoint(
                            x: inkRect.minX + CGFloat(point.x) * inkRect.width,
                            y: inkRect.minY + CGFloat(1.0 - point.y) * inkRect.height
                        ))
                }
                context.strokePath()
            }
        } else {
            let typed = options.typedSignature.trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty {
                let font = CTFontCreateWithName("SnellRoundhand-Bold" as CFString, 26 * CGFloat(options.scale), nil)
                let attr = NSAttributedString(
                    string: typed, attributes: coreTextAttributes(font: font, color: inkColor))
                let line = CTLineCreateWithAttributedString(attr)
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: inkRect.minX + 4, y: inkRect.minY + inkRect.height * 0.22)
                CTLineDraw(line, context)
            }
        }

        // Baseline rule + optional label/date beneath signature.
        context.setStrokeColor(CGColor(red: 0.35, green: 0.35, blue: 0.4, alpha: 0.5))
        context.setLineWidth(0.75)
        context.beginPath()
        context.move(to: CGPoint(x: stampRect.minX, y: inkRect.minY))
        context.addLine(to: CGPoint(x: stampRect.maxX, y: inkRect.minY))
        context.strokePath()

        var metaParts: [String] = []
        let trimmedLabel = options.stampLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty { metaParts.append(trimmedLabel) }
        if options.includeDate, !options.dateText.isEmpty { metaParts.append(options.dateText) }
        if !metaParts.isEmpty {
            let metaFont = CTFontCreateWithName("Helvetica" as CFString, 9.5, nil)
            let metaColor = CGColor(red: 0.25, green: 0.25, blue: 0.3, alpha: 0.9)
            let metaAttr = NSAttributedString(
                string: metaParts.joined(separator: " · "),
                attributes: coreTextAttributes(font: metaFont, color: metaColor)
            )
            let metaLine = CTLineCreateWithAttributedString(metaAttr)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: stampRect.minX + 2, y: stampRect.minY + 4)
            CTLineDraw(metaLine, context)
        }
        context.restoreGState()
    }
}

// MARK: - Docs (Markdown / HTML / RTF / Text) to PDF

public enum PDFDocumentInputKind: String, Sendable {
    case markdown, html, rtf, plainText

    public static func detect(for url: URL) -> PDFDocumentInputKind? {
        switch url.pathExtension.lowercased() {
        case "md", "markdown": .markdown
        case "html", "htm": .html
        case "rtf": .rtf
        case "txt", "text", "log": .plainText
        default: nil
        }
    }
}

public enum PDFDocumentConverter {
    static let supportedExtensions: Set<String> = ["md", "markdown", "html", "htm", "rtf", "txt", "text", "log"]

    public static func isSupportedDocument(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    public static func convert(
        input: URL,
        output: URL,
        pageSize: PDFImagePageSize = .letter,
        margins: CGFloat = 48,
        progress: @Sendable (PDFProgress) -> Void = { _ in },
        checkpoint: () throws -> Void = { try Task.checkCancellation() }
    ) throws {
        guard let kind = PDFDocumentInputKind.detect(for: input) else {
            throw PDFError.invalidInput
        }
        try checkpoint()
        let data = try Data(contentsOf: input)
        let attributed = try buildAttributedString(from: data, kind: kind)
        guard attributed.length > 0 else { throw PDFError.invalidInput }

        let targetSize = pageSize.pointSize ?? CGSize(width: 612, height: 792)
        var pageBox = CGRect(origin: .zero, size: targetSize)
        let textRect = pageBox.insetBy(dx: margins, dy: margins)

        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).doc.partial.pdf")
        defer { try? FileManager.default.removeItem(at: partial) }

        guard let consumer = CGDataConsumer(url: partial as CFURL),
            let context = CGContext(consumer: consumer, mediaBox: &pageBox, nil)
        else { throw PDFError.write }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        var currentLocation = 0
        let totalLength = attributed.length
        progress(PDFProgress(completed: 0, total: max(1, totalLength)))

        while currentLocation < totalLength {
            try checkpoint()
            let boxData = Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size) as CFData
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(pageBox)

            let path = CGMutablePath()
            path.addRect(textRect)
            let frame = CTFramesetterCreateFrame(
                framesetter, CFRange(location: currentLocation, length: 0), path, nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            guard visibleRange.length > 0 else { break }
            currentLocation += visibleRange.length
            progress(PDFProgress(completed: min(currentLocation, totalLength), total: totalLength))
        }
        context.closePDF()

        guard let check = PDFDocument(url: partial), check.pageCount >= 1 else {
            throw PDFError.verification("converted document pages")
        }
        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? PDFError.exists : PDFError.write
        }
    }

    private static func buildAttributedString(from data: Data, kind: PDFDocumentInputKind) throws -> NSAttributedString
    {
        let bodyFont = CTFontCreateWithName("Helvetica" as CFString, 11.5, nil)
        let boldFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 11.5, nil)
        let heading1Font = CTFontCreateWithName("Helvetica-Bold" as CFString, 20, nil)
        let heading2Font = CTFontCreateWithName("Helvetica-Bold" as CFString, 16, nil)
        let heading3Font = CTFontCreateWithName("Helvetica-Bold" as CFString, 13.5, nil)
        let monoFont = CTFontCreateWithName("Menlo-Regular" as CFString, 10.5, nil)
        let textColor = CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1)

        switch kind {
        case .plainText:
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            return NSAttributedString(string: text, attributes: coreTextAttributes(font: bodyFont, color: textColor))

        case .rtf:
            #if canImport(AppKit)
                let attr = try NSAttributedString(
                    data: data,
                    options: [.documentType: NSAttributedString.DocumentType.rtf],
                    documentAttributes: nil)
                return attr
            #elseif canImport(UIKit)
                let attr = try NSAttributedString(
                    data: data,
                    options: [.documentType: NSAttributedString.DocumentType.rtf],
                    documentAttributes: nil)
                return attr
            #else
                let text = String(decoding: data, as: UTF8.self)
                return NSAttributedString(
                    string: text, attributes: coreTextAttributes(font: bodyFont, color: textColor))
            #endif

        case .html:
            let raw = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let stripped = stripHTMLToPlainParagraphs(raw)
            return NSAttributedString(
                string: stripped, attributes: coreTextAttributes(font: bodyFont, color: textColor))

        case .markdown:
            let raw = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let result = NSMutableAttributedString()
            let lines = raw.components(separatedBy: .newlines)
            var inCodeBlock = false
            for (idx, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") {
                    inCodeBlock.toggle()
                    continue
                }
                let suffix = idx == lines.count - 1 ? "" : "\n"
                if inCodeBlock {
                    result.append(
                        NSAttributedString(
                            string: line + suffix,
                            attributes: coreTextAttributes(font: monoFont, color: textColor)))
                } else if trimmed.hasPrefix("### ") {
                    result.append(
                        NSAttributedString(
                            string: String(trimmed.dropFirst(4)) + suffix,
                            attributes: coreTextAttributes(font: heading3Font, color: textColor)))
                } else if trimmed.hasPrefix("## ") {
                    result.append(
                        NSAttributedString(
                            string: String(trimmed.dropFirst(3)) + suffix,
                            attributes: coreTextAttributes(font: heading2Font, color: textColor)))
                } else if trimmed.hasPrefix("# ") {
                    result.append(
                        NSAttributedString(
                            string: String(trimmed.dropFirst(2)) + suffix,
                            attributes: coreTextAttributes(font: heading1Font, color: textColor)))
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    result.append(
                        NSAttributedString(
                            string: "• " + String(trimmed.dropFirst(2)) + suffix,
                            attributes: coreTextAttributes(font: bodyFont, color: textColor)))
                } else if let attributed = try? AttributedString(
                    markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                {
                    let lineResult = NSMutableAttributedString()
                    for run in attributed.runs {
                        let text = String(attributed[run.range].characters)
                        let isBold = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
                        let isCode = run.inlinePresentationIntent?.contains(.code) == true
                        let font = isCode ? monoFont : (isBold ? boldFont : bodyFont)
                        lineResult.append(
                            NSAttributedString(
                                string: text, attributes: coreTextAttributes(font: font, color: textColor)))
                    }
                    lineResult.append(
                        NSAttributedString(
                            string: suffix, attributes: coreTextAttributes(font: bodyFont, color: textColor)))
                    result.append(lineResult)
                } else {
                    result.append(
                        NSAttributedString(
                            string: line + suffix,
                            attributes: coreTextAttributes(font: bodyFont, color: textColor)))
                }
            }
            return result
        }
    }

    private static func stripHTMLToPlainParagraphs(_ html: String) -> String {
        var text = html
        // Remove <script> and <style> blocks completely.
        text = text.replacingOccurrences(
            of: #"(?is)<(script|style)\b[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(
            of: #"(?i)<\s*(br|p|div|h[1-6]|li|tr)\b[^>]*>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Shared Finalizer

private func coreTextAttributes(font: CTFont, color: CGColor) -> [NSAttributedString.Key: Any] {
    [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ]
}

private func finalizeRenderedPDF(partial: URL, expected: PDFDocument, output: URL) throws {
    guard let rendered = PDFDocument(url: partial) else {
        throw PDFError.verification("unreadable rendered output")
    }
    rendered.documentAttributes = expected.documentAttributes
    for index in 0..<min(expected.pageCount, rendered.pageCount) {
        guard let src = expected.page(at: index), let dst = rendered.page(at: index) else { continue }
        dst.rotation = src.rotation
        for displayBox: PDFDisplayBox in [.cropBox, .bleedBox, .trimBox, .artBox] {
            dst.setBounds(src.bounds(for: displayBox), for: displayBox)
        }
    }
    let stampedPartial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).final.partial.pdf")
    defer { try? FileManager.default.removeItem(at: stampedPartial) }
    guard rendered.write(to: stampedPartial) else { throw PDFError.write }
    guard let check = PDFDocument(url: stampedPartial) else {
        throw PDFError.verification("unreadable output")
    }
    if let reason = PDFVerification.mismatchCompressed(expected: expected, actual: check) {
        throw PDFError.verification(reason)
    }
    guard link(stampedPartial.path, output.path) == 0 else {
        throw errno == EEXIST ? PDFError.exists : PDFError.write
    }
}
