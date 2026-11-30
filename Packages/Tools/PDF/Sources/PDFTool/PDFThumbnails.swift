import CoreGraphics
import Foundation
import PDFKit
import SwiftUI

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// Page images, rendered off the main actor and kept until the chosen file changes. The documents it opens are
/// read through a coordinated, security-scoped read and live only inside this actor.
actor PDFThumbnailCache {
    private struct Key: Hashable {
        let url: URL
        let page: Int
        let side: Int
    }

    private var documents: [URL: PDFDocument] = [:]
    private var images: [Key: CGImage] = [:]

    /// The page's image fitting a square of `side` points at `scale`, nil when it can't be drawn (locked file).
    func image(url: URL, page: Int, side: CGFloat, scale: CGFloat) -> CGImage? {
        let pixels = max(Int((side * scale).rounded()), 1)
        let key = Key(url: url, page: page, side: pixels)
        if let cached = images[key] { return cached }
        guard let document = document(for: url), let pdfPage = document.page(at: page) else { return nil }
        let image = Self.render(pdfPage, pixels: pixels)
        if let image { images[key] = image }
        return image
    }

    /// Forgets one file: its pages are no longer in use.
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
        let loaded = try? PDFDocumentInspector.coordinatedRead(url) { readable -> PDFDocument? in
            guard let data = try? Data(contentsOf: readable, options: .mappedIfSafe) else { return nil }
            return PDFDocument(data: data)
        }
        guard let document = loaded ?? nil, !document.isLocked else { return nil }
        documents[url] = document
        return document
    }

    private static func render(_ page: PDFPage, pixels: Int) -> CGImage? {
        let image = page.thumbnail(of: CGSize(width: pixels, height: pixels), for: .cropBox)
        #if canImport(AppKit)
            return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
            return image.cgImage
        #endif
    }
}

/// Where a page sits inside a square cell: it keeps its shape and fills the cell's longer side. A quarter turn
/// still fits, because the turned page is the same rectangle on its side.
enum PDFThumbnailLayout {
    static func fittedSize(aspect: CGFloat, side: CGFloat) -> CGSize {
        let aspect = aspect > 0 ? aspect : 1
        return aspect >= 1 ? CGSize(width: side, height: side / aspect) : CGSize(width: side * aspect, height: side)
    }
}

/// One page (or a file's first page) as an image, loaded when it appears. Decorative: the cell around it speaks.
struct PDFThumbnailView: View {
    let cache: PDFThumbnailCache
    let url: URL
    var page = 0
    let side: CGFloat
    var turn = 0
    var symbol = "doc.richtext"
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                let size = PDFThumbnailLayout.fittedSize(
                    aspect: CGFloat(image.width) / CGFloat(max(image.height, 1)), side: side)
                Image(decorative: image, scale: scale)
                    .resizable()
                    .frame(width: size.width, height: size.height)
                    .background(.white)
                    .clipShape(.rect(cornerRadius: 3))
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .rotationEffect(.degrees(Double(turn)))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: turn)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: side * 0.4))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
        .task(id: "\(url.absoluteString)#\(page)#\(Int(side))") {
            image = await cache.image(url: url, page: page, side: side, scale: scale)
        }
    }
}
