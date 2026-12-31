import AppCore
import CoreGraphics
import Foundation
import Testing
@testable import PDFTool

@Suite("PDFThumbnailCache")
struct PDFThumbnailCacheTests {
    private static func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "PDFThumbnailCacheTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func makeFixturePDF(at url: URL, pageCount: Int) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 280)
        let context = try #require(CGContext(url as CFURL, mediaBox: &mediaBox, nil))
        for pageIndex in 0..<pageCount {
            context.beginPDFPage(nil)
            let shade = CGFloat(pageIndex % 5) * 0.15 + 0.2
            context.setFillColor(red: shade, green: 0.4, blue: 0.8, alpha: 1.0)
            context.fill(CGRect(x: 20, y: 20, width: 160, height: 240))
            context.endPDFPage()
        }
        context.closePDF()
    }

    @Test func cachesRenderedThumbnailAndReusesOnRepeatRequest() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pdfURL = dir.appending(path: "report.pdf")
        try Self.makeFixturePDF(at: pdfURL, pageCount: 2)

        let cache = PDFThumbnailCache(notificationCenter: NotificationCenter())

        let first = try #require(await cache.image(url: pdfURL, page: 0, side: 64, scale: 2))
        let afterFirst = await cache.stats()
        #expect(afterFirst.entryCount == 1)
        #expect(afterFirst.misses == 1)
        #expect(afterFirst.hits == 0)
        #expect(afterFirst.totalCostBytes == StudioImageCache.pixelByteCost(of: first))

        let second = try #require(await cache.image(url: pdfURL, page: 0, side: 64, scale: 2))
        let afterSecond = await cache.stats()
        #expect(second.width == first.width)
        #expect(second.height == first.height)
        #expect(afterSecond.entryCount == 1)
        #expect(afterSecond.misses == 1)
        #expect(afterSecond.hits == 1)

        let missingPage = await cache.image(url: pdfURL, page: 99, side: 64, scale: 2)
        #expect(missingPage == nil)
    }

    @Test func dropInvalidatesOnlyTargetFileAndDropAllClearsCache() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let firstURL = dir.appending(path: "doc.pdf")
        let similarPrefixURL = dir.appending(path: "doc-extra.pdf")
        try Self.makeFixturePDF(at: firstURL, pageCount: 1)
        try Self.makeFixturePDF(at: similarPrefixURL, pageCount: 1)

        let cache = PDFThumbnailCache(notificationCenter: NotificationCenter())

        _ = try #require(await cache.image(url: firstURL, page: 0, side: 64, scale: 1))
        _ = try #require(await cache.image(url: similarPrefixURL, page: 0, side: 64, scale: 1))
        #expect(await cache.stats().entryCount == 2)

        await cache.drop(firstURL)
        #expect(await cache.stats().entryCount == 1)

        let beforeReuse = await cache.stats()
        _ = try #require(await cache.image(url: similarPrefixURL, page: 0, side: 64, scale: 1))
        let afterReuse = await cache.stats()
        #expect(afterReuse.hits == beforeReuse.hits + 1)

        _ = try #require(await cache.image(url: firstURL, page: 0, side: 64, scale: 1))
        let afterRerender = await cache.stats()
        #expect(afterRerender.misses == afterReuse.misses + 1)
        #expect(afterRerender.entryCount == 2)

        await cache.dropAll()
        let afterDropAll = await cache.stats()
        #expect(afterDropAll.entryCount == 0)
        #expect(afterDropAll.totalCostBytes == 0)
    }

    @Test func byteBudgetEvictsOlderPagesWhenBudgetExceeded() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pdfURL = dir.appending(path: "multipage.pdf")
        try Self.makeFixturePDF(at: pdfURL, pageCount: 5)

        let probeCache = PDFThumbnailCache(notificationCenter: NotificationCenter())
        let sampleImage = try #require(await probeCache.image(url: pdfURL, page: 0, side: 64, scale: 2))
        let singlePageCost = StudioImageCache.pixelByteCost(of: sampleImage)
        #expect(singlePageCost > 0)

        let budget = singlePageCost * 2 + (singlePageCost / 2)
        let boundedCache = PDFThumbnailCache(
            maxCostBytes: budget,
            maxEntries: 10,
            notificationCenter: NotificationCenter()
        )

        for page in 0..<5 {
            _ = try #require(await boundedCache.image(url: pdfURL, page: page, side: 64, scale: 2))
        }

        let stats = await boundedCache.stats()
        #expect(stats.entryCount == 2)
        #expect(stats.totalCostBytes <= budget)
        #expect(stats.evictions == 3)
    }

    @Test @MainActor func memoryPressureEvictsCachedPDFThumbnails() async throws {
        let dir = try Self.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pdfURL = dir.appending(path: "pressure.pdf")
        try Self.makeFixturePDF(at: pdfURL, pageCount: 4)

        let center = NotificationCenter()
        let cache = PDFThumbnailCache(notificationCenter: center)

        for page in 0..<4 {
            _ = try #require(await cache.image(url: pdfURL, page: page, side: 48, scale: 1))
        }
        #expect(await cache.stats().entryCount == 4)

        await cache.handleMemoryPressure(.warning)
        let afterWarning = await cache.stats()
        #expect(afterWarning.entryCount == 2)
        #expect(afterWarning.evictions == 2)

        AppMemoryPressureBus.postLowMemory(center: center)
        let afterCriticalBus = await cache.stats()
        #expect(afterCriticalBus.entryCount == 0)
        #expect(afterCriticalBus.totalCostBytes == 0)
        #expect(afterCriticalBus.evictions == 4)
    }

    @Test func defaultBudgetMatchesPlatformBudget() async {
        let cache = PDFThumbnailCache(notificationCenter: NotificationCenter())
        let stats = await cache.stats()

        #if os(macOS)
            #expect(PDFThumbnailCache.defaultMaxCostBytes == 48 * 1024 * 1024)
        #else
            #expect(PDFThumbnailCache.defaultMaxCostBytes == 24 * 1024 * 1024)
        #endif
        #expect(stats.maxCostBytes == PDFThumbnailCache.defaultMaxCostBytes)
    }
}
