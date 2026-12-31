import CoreGraphics
import Foundation
import MediaEngine
import PDFKit

/// A single page entry in a visual page-organization plan.
public struct PDFPageSpec: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let sourcePageIndex: Int
    public var rotationDegrees: Int {
        didSet { rotationDegrees = Self.normalizedRotation(rotationDegrees) }
    }

    public init(id: UUID = UUID(), sourcePageIndex: Int, rotationDegrees: Int = 0) {
        self.id = id
        self.sourcePageIndex = sourcePageIndex
        self.rotationDegrees = Self.normalizedRotation(rotationDegrees)
    }

    /// Normalizes any degree value to the nearest quarter-turn in `{0, 90, 180, 270}`.
    public static func normalizedRotation(_ degrees: Int) -> Int {
        let quarterTurns = Int((Double(degrees) / 90.0).rounded())
        return ((quarterTurns % 4) + 4) % 4 * 90
    }

    public mutating func rotateClockwise() {
        rotationDegrees = Self.normalizedRotation(rotationDegrees + 90)
    }

    public func rotatedClockwise() -> PDFPageSpec {
        PDFPageSpec(id: id, sourcePageIndex: sourcePageIndex, rotationDegrees: rotationDegrees + 90)
    }
}

/// Errors thrown while inspecting or exporting an organized PDF.
public enum PDFPageOrganizerError: LocalizedError, Equatable, Sendable {
    case emptyPages
    case unreadableSource(String)
    case lockedSource(String)
    case pageOutOfRange(index: Int, pageCount: Int)
    case writeFailed(String)
    case verificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPages:
            "Select at least one page before saving."
        case .unreadableSource(let name):
            "Could not open “\(name)” as a readable PDF."
        case .lockedSource(let name):
            "“\(name)” is password-protected. Unlock it first, then organize its pages."
        case .pageOutOfRange(let index, let pageCount):
            "Page \(index + 1) is outside the document’s \(pageCount) pages."
        case .writeFailed(let reason):
            "Could not save the organized PDF: \(reason)"
        case .verificationFailed(let reason):
            "The saved PDF could not be verified (\(reason))."
        }
    }
}

/// Offline PDF page inspection, off-main thumbnail rendering, and atomic page-organization export.
public enum PDFPageOrganizer {
    /// Returns the number of pages in a readable, unlocked PDF document.
    public static func loadPageCount(of url: URL) throws -> Int {
        try readCoordinated(url) { readable in
            guard let document = PDFDocument(url: readable) else {
                throw PDFPageOrganizerError.unreadableSource(url.lastPathComponent)
            }
            if document.isLocked {
                throw PDFPageOrganizerError.lockedSource(url.lastPathComponent)
            }
            guard document.pageCount > 0 else {
                throw PDFPageOrganizerError.unreadableSource(url.lastPathComponent)
            }
            return document.pageCount
        }
    }

    /// Renders a single PDF page to a `CGImage` off the main actor using CoreGraphics, honoring both the page's
    /// intrinsic rotation and an additional clockwise `rotationDegrees`.
    public static func renderThumbnail(
        of url: URL,
        pageIndex: Int,
        rotationDegrees: Int = 0,
        maxDimension: CGFloat
    ) -> CGImage? {
        guard pageIndex >= 0, maxDimension > 0 else { return nil }
        let rendered: CGImage?? = try? readCoordinated(url) { readable in
            guard let document = PDFDocument(url: readable),
                !document.isLocked,
                pageIndex < document.pageCount,
                let page = document.page(at: pageIndex)
            else {
                return nil
            }
            return renderThumbnail(page: page, rotationDegrees: rotationDegrees, maxDimension: maxDimension)
        }
        return rendered ?? nil
    }

    /// Builds a new PDF containing copies of the requested `pages` in order with cumulative rotations, preserves
    /// crop and media boxes, verifies the output, and commits it atomically with a unique non-overwriting name.
    public static func buildOrganizedPDF(
        source: URL,
        pages: [PDFPageSpec],
        outputDirectory: URL,
        fileNameSuffix: String = "organized",
        progress: @Sendable (PDFProgress) -> Void = { _ in },
        checkpoint: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> URL {
        guard !pages.isEmpty else { throw PDFPageOrganizerError.emptyPages }
        try checkpoint()

        let outAccess = outputDirectory.startAccessingSecurityScopedResource()
        defer { if outAccess { outputDirectory.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let built = try readCoordinated(source) { readable -> (PDFDocument, [Int]) in
            guard let sourceDoc = PDFDocument(url: readable) else {
                throw PDFPageOrganizerError.unreadableSource(source.lastPathComponent)
            }
            if sourceDoc.isLocked {
                throw PDFPageOrganizerError.lockedSource(source.lastPathComponent)
            }
            let totalSourcePages = sourceDoc.pageCount
            guard totalSourcePages > 0 else {
                throw PDFPageOrganizerError.unreadableSource(source.lastPathComponent)
            }

            for spec in pages {
                guard (0..<totalSourcePages).contains(spec.sourcePageIndex) else {
                    throw PDFPageOrganizerError.pageOutOfRange(index: spec.sourcePageIndex, pageCount: totalSourcePages)
                }
            }

            let outputDoc = PDFDocument()
            outputDoc.documentAttributes = sourceDoc.documentAttributes
            var expectedRotations: [Int] = []
            expectedRotations.reserveCapacity(pages.count)
            progress(PDFProgress(completed: 0, total: pages.count))

            for (outputIndex, spec) in pages.enumerated() {
                try checkpoint()
                guard let sourcePage = sourceDoc.page(at: spec.sourcePageIndex),
                    let pageCopy = sourcePage.copy() as? PDFPage
                else {
                    throw PDFPageOrganizerError.unreadableSource(source.lastPathComponent)
                }

                let mediaBox = sourcePage.bounds(for: .mediaBox)
                if !mediaBox.isEmpty {
                    pageCopy.setBounds(mediaBox, for: .mediaBox)
                }
                let cropBox = sourcePage.bounds(for: .cropBox)
                if !cropBox.isEmpty {
                    pageCopy.setBounds(cropBox, for: .cropBox)
                }

                let combinedRotation = PDFPageSpec.normalizedRotation(sourcePage.rotation + spec.rotationDegrees)
                pageCopy.rotation = combinedRotation
                expectedRotations.append(combinedRotation)
                outputDoc.insert(pageCopy, at: outputIndex)
                progress(PDFProgress(completed: outputIndex + 1, total: pages.count))
            }

            return (outputDoc, expectedRotations)
        }

        let (outputDoc, expectedRotations) = built
        let tempURL = outputDirectory.appending(path: ".\(UUID().uuidString).organized.partial.pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try checkpoint()
        guard outputDoc.write(to: tempURL) else {
            throw PDFPageOrganizerError.writeFailed("PDFKit could not write the file.")
        }
        try checkpoint()

        guard let verified = PDFDocument(url: tempURL) else {
            throw PDFPageOrganizerError.verificationFailed("output PDF could not be reopened")
        }
        guard verified.pageCount == pages.count else {
            throw PDFPageOrganizerError.verificationFailed(
                "expected \(pages.count) pages, got \(verified.pageCount)")
        }
        for (index, expectedRotation) in expectedRotations.enumerated() {
            guard let actualPage = verified.page(at: index),
                PDFPageSpec.normalizedRotation(actualPage.rotation) == expectedRotation
            else {
                throw PDFPageOrganizerError.verificationFailed("rotation mismatch on page \(index + 1)")
            }
        }

        let stem = PDFOutputName.sanitizedStem(source.deletingPathExtension().lastPathComponent)
        let suffixPart = sanitizedSuffix(fileNameSuffix)
        let baseName = suffixPart.isEmpty ? stem : "\(stem)-\(suffixPart)"

        for attempt in 1...10_000 {
            try checkpoint()
            let fileName = attempt == 1 ? "\(baseName).pdf" : "\(baseName)-\(attempt).pdf"
            let candidate = outputDirectory.appending(path: fileName)
            do {
                try AtomicOutput.moveWithoutReplacing(tempURL, to: candidate)
                return candidate
            } catch let posix as POSIXError where posix.code == .EEXIST {
                continue
            } catch {
                throw PDFPageOrganizerError.writeFailed(error.localizedDescription)
            }
        }
        throw PDFPageOrganizerError.writeFailed("Could not find an available destination file name.")
    }

    static func renderThumbnail(page: PDFPage, rotationDegrees: Int, maxDimension: CGFloat) -> CGImage? {
        guard maxDimension > 0 else { return nil }
        let cropBox = page.bounds(for: .cropBox)
        let displayBox: PDFDisplayBox = cropBox.isEmpty ? .mediaBox : .cropBox
        let box = cropBox.isEmpty ? page.bounds(for: .mediaBox) : cropBox
        guard box.width > 0, box.height > 0 else { return nil }

        let totalRotation = PDFPageSpec.normalizedRotation(page.rotation + rotationDegrees)
        let orientedWidth = (totalRotation == 90 || totalRotation == 270) ? box.height : box.width
        let orientedHeight = (totalRotation == 90 || totalRotation == 270) ? box.width : box.height
        let longestSide = max(orientedWidth, orientedHeight)
        guard longestSide > 0 else { return nil }

        let scale = maxDimension / longestSide
        let pixelWidth = max(1, Int((orientedWidth * scale).rounded()))
        let pixelHeight = max(1, Int((orientedHeight * scale).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: pixelWidth * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }

        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        context.saveGState()
        context.scaleBy(x: CGFloat(pixelWidth) / orientedWidth, y: CGFloat(pixelHeight) / orientedHeight)
        switch totalRotation {
        case 90:
            context.translateBy(x: 0, y: box.width)
            context.rotate(by: -.pi / 2)
        case 180:
            context.translateBy(x: box.width, y: box.height)
            context.rotate(by: .pi)
        case 270:
            context.translateBy(x: box.height, y: 0)
            context.rotate(by: .pi / 2)
        default:
            break
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)

        if let cgPage = page.pageRef {
            context.drawPDFPage(cgPage)
        } else {
            page.draw(with: displayBox, to: context)
        }
        context.restoreGState()

        return context.makeImage()
    }

    private static func readCoordinated<Value>(_ url: URL, _ body: (URL) throws -> Value) throws -> Value {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PDFPageOrganizerError.unreadableSource(url.lastPathComponent)
        }
        var coordinationError: NSError?
        var outcome: Result<Value, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            outcome = Result { try body(readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw PDFPageOrganizerError.unreadableSource(url.lastPathComponent) }
        return try outcome.get()
    }

    private static func sanitizedSuffix(_ raw: String) -> String {
        let cleaned = String(
            String.UnicodeScalarView(
                raw.unicodeScalars.compactMap { scalar in
                    if scalar == "/" || scalar == ":" || scalar == "\\" { return "-" }
                    return scalar.properties.generalCategory == .control ? nil : scalar
                }))
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Serializes off-main PDF thumbnail rendering while caching the opened `PDFDocument` per file.
actor PDFOrganizerThumbnailCache {
    private struct Key: Hashable {
        let url: URL
        let pageIndex: Int
        let maxPixels: Int
    }

    private var documents: [URL: PDFDocument] = [:]
    private var images: [Key: CGImage] = [:]

    func thumbnail(for url: URL, pageIndex: Int, maxDimension: CGFloat) -> CGImage? {
        guard !Task.isCancelled, pageIndex >= 0, maxDimension > 0 else { return nil }
        let pixels = max(1, Int(maxDimension.rounded()))
        let key = Key(url: url, pageIndex: pageIndex, maxPixels: pixels)
        if let cached = images[key] { return cached }
        guard let document = document(for: url),
            pageIndex < document.pageCount,
            let page = document.page(at: pageIndex)
        else { return nil }
        guard !Task.isCancelled else { return nil }
        let rendered = PDFPageOrganizer.renderThumbnail(
            page: page, rotationDegrees: 0, maxDimension: CGFloat(pixels))
        if let rendered { images[key] = rendered }
        return rendered
    }

    func drop(_ url: URL) {
        documents[url] = nil
        for key in images.keys where key.url == url { images[key] = nil }
    }

    func dropAll() {
        documents.removeAll()
        images.removeAll()
    }

    private func document(for url: URL) -> PDFDocument? {
        if let known = documents[url] { return known }
        let loaded: PDFDocument?? = try? PDFDocumentInspector.coordinatedRead(url) { readable in
            guard let data = try? Data(contentsOf: readable, options: .mappedIfSafe) else { return nil }
            return PDFDocument(data: data)
        }
        guard let doc = loaded ?? nil, !doc.isLocked else { return nil }
        documents[url] = doc
        return doc
    }
}
