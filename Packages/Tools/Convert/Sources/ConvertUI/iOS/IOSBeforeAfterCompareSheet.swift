#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import CoreGraphics
    import Foundation
    import ImageIO
    import MediaEngine
    import SwiftUI
    import UniformTypeIdentifiers

    /// A completed conversion target ready for interactive before/after comparison on iOS.
    struct IOSCompareTarget: Identifiable, Sendable {
        let job: Job
        let outcome: JobOutcome

        var id: UUID { job.id }
        var original: URL { outcome.source ?? job.source }
        var title: String { outcome.output.isFileURL ? outcome.output.lastPathComponent : job.displayName }
        var isImage: Bool { ConvertTool.isImageJob(job.toolID) }
    }

    /// Full-screen iOS Liquid Glass sheet letting users drag a live `StudioBeforeAfterSlider` curtain across a
    /// finished photo or video frame, scrub video timestamps, and share or reveal the shrunk copy.
    struct IOSCompareResultSheet: View {
        let target: IOSCompareTarget
        let reveal: () -> Void

        @Environment(\.dismiss) private var dismiss
        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var toast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        @State private var before: CGImage?
        @State private var after: CGImage?
        @State private var isLoading = true
        @State private var videoDuration: Double?
        @State private var scrubSeconds: Double = 0

        private var metrics: StudioBeforeAfterMetrics {
            StudioBeforeAfterMetrics(
                beforeLabel: "Original",
                afterLabel: "Shrunk",
                beforeByteSize: target.outcome.bytesBefore,
                afterByteSize: target.outcome.bytesAfter,
                beforeDimensions: before.map { "\($0.width)×\($0.height)" },
                afterDimensions: after.map { "\($0.width)×\($0.height)" }
            )
        }

        private var aspectRatio: CGFloat {
            if let after, after.height > 0 {
                return CGFloat(after.width) / CGFloat(after.height)
            }
            if let before, before.height > 0 {
                return CGFloat(before.width) / CGFloat(before.height)
            }
            return 16.0 / 10.0
        }

        var body: some View {
            NavigationStack {
                VStack(spacing: density.sectionSpacing) {
                    comparisonStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let videoDuration, videoDuration > 0.2, after != nil {
                        scrubberCard(duration: videoDuration)
                    }

                    if before == nil && !isLoading && after != nil {
                        Label(
                            "The original isn't at its old location, so only the shrunk frame is shown.",
                            systemImage: "info.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(density.cardPadding)
                        .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                    }

                    if target.outcome.output.isFileURL {
                        actionFooter
                    }
                }
                .padding(density.cardPadding)
                .navigationTitle(target.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            StudioHaptics.selection()
                            dismiss()
                        }
                    }
                }
            }
            .task(id: target.id) {
                before = nil
                after = nil
                isLoading = true
                let duration = await CompareFrames.duration(of: target.outcome.output)
                videoDuration = duration
                let initialTime = duration.map { CompareSplit.frameTime(duration: $0) } ?? 0
                scrubSeconds = initialTime
                async let originalFrame = CompareFrames.frame(
                    of: target.original, at: duration != nil ? initialTime : nil)
                async let convertedFrame = CompareFrames.frame(
                    of: target.outcome.output, at: duration != nil ? initialTime : nil)
                before = await originalFrame
                after = await convertedFrame
                isLoading = false
            }
            .task(id: scrubSeconds) {
                guard let duration = videoDuration, duration > 0, !isLoading else { return }
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
                async let originalFrame = CompareFrames.frame(of: target.original, at: scrubSeconds)
                async let convertedFrame = CompareFrames.frame(of: target.outcome.output, at: scrubSeconds)
                let (loadedBefore, loadedAfter) = await (originalFrame, convertedFrame)
                guard !Task.isCancelled else { return }
                if let loadedBefore { before = loadedBefore }
                if let loadedAfter { after = loadedAfter }
            }
        }

        @ViewBuilder private var comparisonStage: some View {
            if isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading comparison…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            } else if after != nil {
                StudioBeforeAfterSlider(metrics: metrics, allowsZoom: true) {
                    StudioComparisonImageLayer(
                        image: before ?? after,
                        placeholderSystemImage: target.isImage ? "photo" : "film",
                        showsCheckerboard: target.isImage
                    )
                } after: {
                    StudioComparisonImageLayer(
                        image: after,
                        placeholderSystemImage: target.isImage ? "photo" : "film",
                        showsCheckerboard: target.isImage
                    )
                }
                .aspectRatio(aspectRatio, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("iosCompare.slider")
            } else {
                ContentUnavailableView(
                    "Can't Compare",
                    systemImage: target.isImage ? "photo.on.rectangle" : "film",
                    description: Text("The shrunk file couldn't be read.")
                )
            }
        }

        private func scrubberCard(duration: Double) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Frame Time", systemImage: "film.stack")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(formatTimestamp(scrubSeconds)) / \(formatTimestamp(duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $scrubSeconds, in: 0...duration)
                    .accessibilityLabel("Comparison frame timestamp")
                    .accessibilityValue(formatTimestamp(scrubSeconds))
            }
            .padding(density.cardPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        }

        private var actionFooter: some View {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ActivityText.sizeChange(target.outcome))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                    let saved = ActivityText.saved(target.outcome)
                    if !saved.isEmpty {
                        Text(saved)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                Button {
                    StudioHaptics.selection()
                    reveal()
                    toast?.show("Opened in Files", systemImage: "folder.fill", tint: .blue)
                } label: {
                    Label("Files", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                ShareLink(item: target.outcome.output) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(density.cardPadding)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: metrics.isReduction ? .green : nil
            )
            .shadow(color: .black.opacity(reduceTransparency ? 0.05 : 0.1), radius: 10, y: 3)
            .animation(Motion.animation(.snappy, reduceMotion: reduceMotion), value: target.id)
        }

        private func formatTimestamp(_ seconds: Double) -> String {
            let whole = max(0, Int(seconds))
            let tenths = max(0, Int(((seconds - Double(whole)) * 10).rounded(.down))) % 10
            return String(format: "%d:%02d.%d", whole / 60, whole % 60, tenths)
        }
    }

    /// Compact inline before/after curtain shown inside iOS detail sheets when a completed shrunk output exists.
    struct IOSInlineCompletedCompareCard: View {
        let target: IOSCompareTarget
        let openFullScreen: () -> Void

        @Environment(\.studioDensity) private var density
        @State private var before: CGImage?
        @State private var after: CGImage?
        @State private var isLoading = true

        private var metrics: StudioBeforeAfterMetrics {
            StudioBeforeAfterMetrics(
                beforeLabel: "Original",
                afterLabel: "Shrunk",
                beforeByteSize: target.outcome.bytesBefore,
                afterByteSize: target.outcome.bytesAfter
            )
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Before & After", systemImage: "rectangle.split.2x1")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button {
                        StudioHaptics.selection()
                        openFullScreen()
                    } label: {
                        Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("Expand before and after comparison")
                }

                Group {
                    if isLoading {
                        ProgressView("Loading preview…")
                            .frame(maxWidth: .infinity)
                            .frame(height: density == .compact ? 170 : 200)
                            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                    } else if after != nil {
                        StudioBeforeAfterSlider(metrics: metrics) {
                            StudioComparisonImageLayer(
                                image: before ?? after,
                                placeholderSystemImage: target.isImage ? "photo" : "film",
                                showsCheckerboard: target.isImage
                            )
                        } after: {
                            StudioComparisonImageLayer(
                                image: after,
                                placeholderSystemImage: target.isImage ? "photo" : "film",
                                showsCheckerboard: target.isImage
                            )
                        }
                        .frame(height: density == .compact ? 180 : 220)
                    }
                }
            }
            .padding(.vertical, 4)
            .task(id: target.id) {
                isLoading = true
                async let originalFrame = CompareFrames.frame(of: target.original, maxPixel: 1000)
                async let shrunkFrame = CompareFrames.frame(of: target.outcome.output, maxPixel: 1000)
                before = await originalFrame
                after = await shrunkFrame
                isLoading = false
            }
        }
    }

    /// iOS 26 Liquid Glass live before/after image comparator powered by `StudioBeforeAfterSlider` and
    /// `ImageConverter`.
    struct IOSImageLiveCompareSheet: View {
        let sourceURL: URL
        let sourceUTI: String
        @Binding var options: ImageAdvancedOptions
        let onDismiss: () -> Void

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        @State private var originalImage: CGImage?
        @State private var originalBytes: Int64 = 0
        @State private var convertedImage: CGImage?
        @State private var compressedBytes: Int64?
        @State private var outputFormat: ImageOutputFormat?
        @State private var isLoadingOriginal = true
        @State private var isUpdating = false
        @State private var errorMessage: String?

        private struct PreviewKey: Equatable, Sendable {
            let sourceURL: URL
            let spec: ImageSpec
        }

        private var requestKey: PreviewKey {
            PreviewKey(sourceURL: sourceURL, spec: options.spec)
        }

        private var afterLabel: String {
            let resolved = outputFormat ?? options.format.resolvedFormat(sourceUTI: sourceUTI)
            if options.isLossless && resolved.supportsLossless {
                return "\(resolved.title) Lossless"
            }
            if resolved.supportsLossyQuality {
                return "\(resolved.title) \(Int(options.qualityPercent.rounded()))%"
            }
            return resolved.title
        }

        private var metrics: StudioBeforeAfterMetrics {
            StudioBeforeAfterMetrics(
                beforeLabel: "Original",
                afterLabel: afterLabel,
                beforeByteSize: originalBytes > 0 ? originalBytes : nil,
                afterByteSize: compressedBytes,
                beforeDimensions: originalImage.map { "\($0.width)×\($0.height)" },
                afterDimensions: convertedImage.map { "\($0.width)×\($0.height)" }
            )
        }

        private var aspectRatio: CGFloat {
            if let originalImage, originalImage.height > 0 {
                return CGFloat(originalImage.width) / CGFloat(originalImage.height)
            }
            return 4.0 / 3.0
        }

        var body: some View {
            NavigationStack {
                VStack(spacing: density.sectionSpacing) {
                    previewStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    VStack(alignment: .leading, spacing: 8) {
                        QuickImageFormatBar(options: $options, sourceUTI: sourceUTI, showsQualityDetails: false)
                    }
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                }
                .padding(density.cardPadding)
                .navigationTitle(sourceURL.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            StudioHaptics.selection()
                            onDismiss()
                        }
                    }
                }
            }
            .task(id: sourceURL) {
                originalImage = nil
                originalBytes = 0
                convertedImage = nil
                compressedBytes = nil
                outputFormat = nil
                errorMessage = nil
                isLoadingOriginal = true

                let snapshot = await IOSImageCompareLoader.loadOriginal(sourceURL: sourceURL)
                guard !Task.isCancelled else { return }
                originalImage = snapshot?.image
                originalBytes = snapshot?.byteSize ?? 0
                isLoadingOriginal = false
            }
            .task(id: requestKey) {
                let isInitialLoad = convertedImage == nil && errorMessage == nil
                if !isInitialLoad {
                    do {
                        try await Task.sleep(for: .milliseconds(250))
                    } catch {
                        return
                    }
                }
                guard !Task.isCancelled else { return }

                isUpdating = true
                errorMessage = nil
                do {
                    let result = try await IOSImageCompareLoader.renderPreview(
                        sourceURL: sourceURL,
                        sourceUTI: sourceUTI,
                        spec: options.spec,
                        originalBytes: originalBytes
                    )
                    guard !Task.isCancelled else { return }
                    convertedImage = result.image
                    compressedBytes = result.compressedBytes
                    outputFormat = result.outputFormat
                    if originalBytes == 0 { originalBytes = result.originalBytes }
                    isUpdating = false
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    errorMessage = error.localizedDescription
                    isUpdating = false
                }
            }
        }

        @ViewBuilder private var previewStage: some View {
            if isLoadingOriginal {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading image…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            } else if let originalImage {
                ZStack {
                    StudioBeforeAfterSlider(metrics: metrics, allowsZoom: true) {
                        StudioComparisonImageLayer(
                            image: originalImage,
                            placeholderSystemImage: "photo",
                            showsCheckerboard: true
                        )
                    } after: {
                        StudioComparisonImageLayer(
                            image: convertedImage ?? originalImage,
                            placeholderSystemImage: "photo",
                            showsCheckerboard: true
                        )
                    }
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("iosImageCompare.slider")

                    if isUpdating {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Updating preview…")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .studioGlassSurface(cornerRadius: 999)
                        .shadow(color: .black.opacity(reduceTransparency ? 0.08 : 0.16), radius: 8, y: 2)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 46)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                    } else if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .studioGlassSurface(cornerRadius: 999, tint: .orange)
                            .padding(.horizontal, 16)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 52)
                    }
                }
                .animation(Motion.animation(.snappy, reduceMotion: reduceMotion), value: isUpdating)
            } else {
                ContentUnavailableView(
                    "Can't Compare Image",
                    systemImage: "photo.on.rectangle",
                    description: Text("The source image couldn't be read.")
                )
            }
        }
    }

    private struct IOSOriginalImageSnapshot: Sendable {
        let image: CGImage
        let byteSize: Int64
    }

    private struct IOSRenderedPreviewSnapshot: Sendable {
        let image: CGImage
        let originalBytes: Int64
        let compressedBytes: Int64
        let outputFormat: ImageOutputFormat
    }

    private enum IOSImageCompareLoader {
        private static let maxPreviewPixel = 2000

        @concurrent
        static func loadOriginal(sourceURL: URL) async -> IOSOriginalImageSnapshot? {
            guard sourceURL.isFileURL else { return nil }
            guard let image = decodeUprightImage(at: sourceURL, maxPixel: maxPreviewPixel) else { return nil }
            return IOSOriginalImageSnapshot(image: image, byteSize: fileSize(at: sourceURL))
        }

        @concurrent
        static func renderPreview(
            sourceURL: URL,
            sourceUTI: String,
            spec: ImageSpec,
            originalBytes: Int64
        ) async throws -> IOSRenderedPreviewSnapshot {
            try Task.checkCancellation()
            let resolvedFormat = spec.format.resolvedFormat(sourceUTI: sourceUTI)
            let ext = resolvedFormat.fileExtension ?? "heic"
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("ios-image-compare-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let tempOutput = tempDir.appendingPathComponent("preview.\(ext)")
            let converter = ImageConverter()
            let result = try await converter.convert(source: sourceURL, to: tempOutput, spec: spec)
            try Task.checkCancellation()

            guard let decoded = decodeUprightImage(at: tempOutput, maxPixel: maxPreviewPixel) else {
                throw ImageConversionError.encoderFailed("Couldn't read the converted preview image.")
            }

            let exactOriginal = originalBytes > 0 ? originalBytes : fileSize(at: sourceURL)
            let exactCompressed = result.byteSize > 0 ? result.byteSize : fileSize(at: tempOutput)
            return IOSRenderedPreviewSnapshot(
                image: decoded,
                originalBytes: exactOriginal,
                compressedBytes: exactCompressed,
                outputFormat: result.outputFormat
            )
        }

        private static func decodeUprightImage(at url: URL, maxPixel: Int) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }

        private static func fileSize(at url: URL) -> Int64 {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(values?.fileSize ?? 0)
        }
    }
#endif
