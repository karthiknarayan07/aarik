@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Darwin
import Foundation

/// Burns timestamped transcript captions into a video copy offline without touching the original file.
public enum AudioSubtitleMuxer {
    public static func burnSubtitles(
        videoURL: URL,
        transcript: TranscriptDocument,
        output: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw AudioError.exists }
        guard !transcript.segments.isEmpty else { throw AudioError.emptyTranscript }

        let asset = AVURLAsset(url: videoURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else { throw AudioError.invalidInput }

        let composition = try await AVVideoComposition.videoComposition(
            with: asset,
            applyingCIFiltersWithHandler: { request in
                let source = request.sourceImage
                let seconds = request.compositionTime.seconds
                guard
                    let active = transcript.segments.first(where: {
                        seconds >= $0.startSeconds && seconds <= max($0.endSeconds, $0.startSeconds + 0.3)
                    }),
                    let overlay = Self.renderCaptionOverlay(
                        text: active.text, extent: source.extent)
                else {
                    request.finish(with: source, context: nil)
                    return
                }
                let composited = overlay.composited(over: source)
                request.finish(with: composited, context: nil)
            })

        let fileType: AVFileType = output.pathExtension.lowercased() == "mp4" ? .mp4 : .mov
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw AudioError.write
        }
        export.videoComposition = composition
        export.metadata = (try? await asset.load(.metadata)) ?? []

        let partial = output.deletingLastPathComponent().appending(
            path: ".\(UUID().uuidString).subtitled.partial.\(output.pathExtension)")
        defer { try? FileManager.default.removeItem(at: partial) }

        progress(0.15)
        try await export.export(to: partial, as: fileType)
        try Task.checkCancellation()

        let check = AVURLAsset(url: partial)
        let checkTracks = try await check.loadTracks(withMediaType: .video)
        guard !checkTracks.isEmpty else { throw AudioError.verification("missing video track") }

        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? AudioError.exists : AudioError.write
        }
        progress(1.0)
    }

    private static func renderCaptionOverlay(text: String, extent: CGRect) -> CIImage? {
        let width = Int(extent.width.rounded())
        let height = Int(extent.height.rounded())
        guard width > 40, height > 40 else { return nil }

        let fontSize = max(16, min(42, CGFloat(height) * 0.042))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafeBytes(of: &alignment) { ptr in
            var setting = CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: ptr.baseAddress!
            )
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attr = NSAttributedString(
            string: text,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                    red: 1, green: 1, blue: 1, alpha: 1),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            ])

        let maxBoxWidth = CGFloat(width) * 0.84
        let framesetter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: attr.length), nil,
            CGSize(width: maxBoxWidth, height: CGFloat(height) * 0.35), nil)

        let padX: CGFloat = 18
        let padY: CGFloat = 10
        let pillWidth = min(CGFloat(width) - 24, ceil(suggested.width) + padX * 2)
        let pillHeight = ceil(suggested.height) + padY * 2
        let pillRect = CGRect(
            x: (CGFloat(width) - pillWidth) / 2,
            y: max(18, CGFloat(height) * 0.06),
            width: pillWidth,
            height: pillHeight
        )

        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 0.78))
        let path = CGPath(roundedRect: pillRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()

        let textRect = pillRect.insetBy(dx: padX, dy: padY)
        let textPath = CGMutablePath()
        textPath.addRect(textRect)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attr.length), textPath, nil)
        CTFrameDraw(frame, ctx)

        guard let image = ctx.makeImage() else { return nil }
        return CIImage(cgImage: image)
    }
}
