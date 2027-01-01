import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import AppServices

@MainActor
private final class FakeClipboardPasteboard: ClipboardPasteboardProviding {
    var changeCount = 0
    var currentImage: ClipboardImagePayload?
    var currentText: String?

    func setExternalImage(_ payload: ClipboardImagePayload) {
        currentImage = payload
        currentText = nil
        changeCount += 1
    }

    func readImage() -> ClipboardImagePayload? { currentImage }

    func writeImage(_ payload: ClipboardImagePayload) {
        currentImage = payload
        currentText = nil
        changeCount += 1
    }

    func writeText(_ string: String) {
        currentText = string
        currentImage = nil
        changeCount += 1
    }
}

private func makeGradientBitmapData(
    width: Int, height: Int, format: ClipboardImageFormat, withGPSAndExif: Bool = false
) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            pixels[offset] = UInt8((x * 255) / max(1, width))
            pixels[offset + 1] = UInt8((y * 255) / max(1, height))
            pixels[offset + 2] = UInt8(((x + y) * 127) / max(1, width + height))
            pixels[offset + 3] = 255
        }
    }
    let context = try #require(
        CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    )
    let cgImage = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(
        CGImageDestinationCreateWithData(output, format.utType.identifier as CFString, 1, nil)
    )
    var props: [CFString: Any] = [:]
    if withGPSAndExif {
        props[kCGImagePropertyGPSDictionary] = [
            kCGImagePropertyGPSLatitude: 37.3349,
            kCGImagePropertyGPSLongitude: -122.0090,
        ]
        props[kCGImagePropertyExifDictionary] = [
            kCGImagePropertyExifUserComment: "Secret Device Serial"
        ]
    }
    CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return output as Data
}

@Suite struct ClipboardGuardTests {
    @Test func optimizerShrinksUncompressedTIFFAndStripsMetadata() async throws {
        let rawTIFF = try makeGradientBitmapData(width: 240, height: 180, format: .tiff, withGPSAndExif: true)
        let payload = ClipboardImagePayload(data: rawTIFF, format: .tiff)

        let outcome = await ClipboardImageOptimizer.optimize(payload, mode: .balanced, stripMetadata: true)
        guard case .optimized(let compact, let originalBytes) = outcome else {
            Issue.record("Expected optimized payload, got \(outcome)")
            return
        }

        #expect(originalBytes == Int64(rawTIFF.count))
        #expect(compact.data.count < rawTIFF.count)

        let source = try #require(CGImageSourceCreateWithData(compact.data as CFData, nil))
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifUserComment] == nil)
    }

    @Test func optimizerSkipsWhenResultIsAlreadyCompact() async throws {
        let alreadyCompact = try makeGradientBitmapData(width: 120, height: 90, format: .jpeg, withGPSAndExif: false)
        let payload = ClipboardImagePayload(data: alreadyCompact, format: .jpeg)

        let outcome = await ClipboardImageOptimizer.optimize(payload, mode: .lossless, stripMetadata: true)
        #expect(outcome == .alreadyOptimal(originalBytes: Int64(alreadyCompact.count)))
    }

    @MainActor
    @Test func guardOptimizesAutomaticallyRestoresOriginalAndAvoidsLooping() async throws {
        let pasteboard = FakeClipboardPasteboard()
        let defaults = UserDefaults(suiteName: "ClipboardGuardTests-\(UUID().uuidString)")!
        let guardModel = ClipboardGuard(pasteboard: pasteboard, defaults: defaults)
        guardModel.isAutoOptimizeEnabled = true

        let rawTIFF = try makeGradientBitmapData(width: 220, height: 160, format: .tiff, withGPSAndExif: true)
        pasteboard.setExternalImage(ClipboardImagePayload(data: rawTIFF, format: .tiff))

        let didOptimize = await guardModel.pollOnce()
        #expect(didOptimize)
        #expect(guardModel.canRestoreOriginal)
        #expect((pasteboard.currentImage?.data.count ?? Int.max) < rawTIFF.count)
        #expect(guardModel.sessionSavedBytes > 0)

        // Subsequent poll at the same changeCount does nothing.
        let didRepeat = await guardModel.pollOnce()
        #expect(!didRepeat)

        // Restore puts exact original bytes back and clears undo state without re-shrinking immediately.
        #expect(guardModel.restoreOriginalClipboard())
        #expect(pasteboard.currentImage?.data == rawTIFF)
        #expect(!guardModel.canRestoreOriginal)
        #expect(guardModel.sessionSavedBytes == 0)
        #expect(await guardModel.pollOnce() == false)
    }

    @MainActor
    @Test func guardExtractsTextToClipboard() async throws {
        let pasteboard = FakeClipboardPasteboard()
        let defaults = UserDefaults(suiteName: "ClipboardGuardOCRTests-\(UUID().uuidString)")!
        let pngData = try makeGradientBitmapData(width: 80, height: 40, format: .png)
        pasteboard.setExternalImage(ClipboardImagePayload(data: pngData, format: .png))

        let guardModel = ClipboardGuard(
            pasteboard: pasteboard,
            defaults: defaults,
            ocrRunner: { _ in "Invoice #4821\nTotal: $99.00" }
        )

        let extracted = await guardModel.extractTextToClipboard()
        #expect(extracted == "Invoice #4821\nTotal: $99.00")
        #expect(pasteboard.currentText == "Invoice #4821\nTotal: $99.00")
        #expect(guardModel.statusMessage == "Copied 2 lines of text.")
        #expect(guardModel.canRestoreOriginal)
        #expect(guardModel.restoreOriginalClipboard())
        #expect(pasteboard.currentImage?.data == pngData)
    }

    @MainActor
    @Test func guardDoesNotOverwriteWhenClipboardChangesMidOptimization() async throws {
        let pasteboard = FakeClipboardPasteboard()
        let defaults = UserDefaults(suiteName: "ClipboardGuardRaceTests-\(UUID().uuidString)")!
        let firstPNG = try makeGradientBitmapData(width: 80, height: 40, format: .png)
        let newerPNG = try makeGradientBitmapData(width: 60, height: 30, format: .png)
        pasteboard.setExternalImage(ClipboardImagePayload(data: firstPNG, format: .png))

        let guardModel = ClipboardGuard(
            pasteboard: pasteboard,
            defaults: defaults,
            optimizer: { payload, _, _ in
                await MainActor.run {
                    pasteboard.setExternalImage(ClipboardImagePayload(data: newerPNG, format: .png))
                }
                return .optimized(
                    payload: ClipboardImagePayload(data: Data([1, 2, 3]), format: .jpeg),
                    originalBytes: Int64(payload.data.count))
            }
        )

        let didWrite = await guardModel.optimizeCurrentClipboard(automatic: false)
        #expect(!didWrite)
        #expect(pasteboard.currentImage?.data == newerPNG)
    }
}
