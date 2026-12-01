import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import PDFKit

enum PDFScanError: Error {
    case empty, write, verification
}

/// Writes one scanned page at a time to a private, newly created output and checks the finished PDF.
actor PDFScanWriter {
    private let output: URL
    private let context: CGContext
    private let imageContext = CIContext()
    private var sizes: [CGSize] = []
    private var closed = false

    init(output: URL) throws {
        guard !FileManager.default.fileExists(atPath: output.path),
            let context = CGContext(output as CFURL, mediaBox: nil, nil)
        else { throw PDFScanError.write }
        self.output = output
        self.context = context
    }

    func append(_ source: CGImage, orientation: CGImagePropertyOrientation = .up) throws {
        let image: CGImage
        if orientation == .up {
            image = source
        } else {
            let oriented = CIImage(cgImage: source).oriented(orientation)
            guard let rendered = imageContext.createCGImage(oriented, from: oriented.extent) else {
                throw PDFScanError.write
            }
            image = rendered
        }
        guard !closed, image.width > 0, image.height > 0 else { throw PDFScanError.write }
        let size = CGSize(width: image.width, height: image.height)
        var bounds = CGRect(origin: .zero, size: size)
        context.beginPDFPage(
            [kCGPDFContextMediaBox as String: Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)] as CFDictionary)
        context.draw(image, in: bounds)
        context.endPDFPage()
        sizes.append(size)
    }

    func cancel() {
        guard !closed else { return }
        closed = true
        context.closePDF()
    }

    func finish() throws {
        guard !closed else { throw PDFScanError.write }
        closed = true
        context.closePDF()
        guard !sizes.isEmpty else { throw PDFScanError.empty }
        guard let pdf = PDFDocument(url: output), pdf.pageCount == sizes.count else { throw PDFScanError.verification }
        for (index, size) in sizes.enumerated() {
            guard let page = pdf.page(at: index), page.bounds(for: .mediaBox).size == size else {
                throw PDFScanError.verification
            }
        }
    }
}
