import AppUI
import Convert
import CoreGraphics
import Foundation
import ImageIO
import MediaEngine
import SwiftUI
import UniformTypeIdentifiers

/// Interactive before/after split-screen image comparator with live re-encoding, exact byte savings badges,
/// zoom loupe (`1×`, `2×`, `4×`) with pan, and inline format/quality controls for macOS and iOS.
public struct ImageBeforeAfterCompareView: View {
    public let sourceURL: URL
    public let sourceUTI: String
    @Binding public var options: ImageAdvancedOptions
    public var onDismiss: () -> Void

    @State private var originalImage: CGImage?
    @State private var originalBytes: Int64 = 0
    @State private var convertedImage: CGImage?
    @State private var metrics: ImageCompareMetrics?
    @State private var previewFormat: ImageOutputFormat?
    @State private var isLoadingOriginal = true
    @State private var isUpdating = false
    @State private var errorMessage: String?

    @State private var splitPosition: Double = 0.5
    @State private var zoom: Double = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var panDragOrigin: CGSize = .zero
    @State private var activeDragMode: DragMode?
    @State private var canvasSize: CGSize = .zero

    @FocusState private var isCanvasFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let zoomLevels: [Double] = [1.0, 2.0, 4.0]
    private static let splitStep: Double = 0.05
    private static let dividerHitTolerance: CGFloat = 32

    public init(
        sourceURL: URL,
        sourceUTI: String? = nil,
        options: Binding<ImageAdvancedOptions>,
        onDismiss: @escaping () -> Void
    ) {
        self.sourceURL = sourceURL
        self.sourceUTI = sourceUTI ?? Self.inferUTI(for: sourceURL)
        self._options = options
        self.onDismiss = onDismiss
    }

    private static func inferUTI(for url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey])
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)
        return type?.identifier ?? UTType.heic.identifier
    }

    private var requestKey: PreviewRequestKey {
        PreviewRequestKey(sourceURL: sourceURL, spec: options.spec)
    }

    private var isViewModified: Bool {
        zoom > 1.0 || panOffset != .zero || abs(splitPosition - 0.5) > 0.001
    }

    private var originalPillText: String {
        let bytes = metrics?.originalBytes ?? originalBytes
        if bytes > 0 {
            return "Original · \(ByteFormat.string(bytes))"
        }
        return "Original"
    }

    private var convertedFormatLabel: String {
        let resolved = previewFormat ?? options.format.resolvedFormat(sourceUTI: sourceUTI)
        if options.isLossless && resolved.supportsLossless {
            return "\(resolved.title) Lossless"
        }
        if resolved.supportsLossyQuality {
            return "\(resolved.title) \(Int(options.qualityPercent.rounded()))%"
        }
        return resolved.title
    }

    private var convertedPillText: String {
        if let metrics {
            let compressed = ByteFormat.string(metrics.compressedBytes)
            return "\(convertedFormatLabel) · \(compressed) (\(metrics.formattedDeltaPercent))"
        }
        return convertedFormatLabel
    }

    private var convertedPillBackground: Color {
        guard let metrics else { return .black.opacity(0.62) }
        if metrics.isSmaller { return .green.opacity(0.84) }
        if metrics.compressedBytes > metrics.originalBytes { return .orange.opacity(0.86) }
        return .black.opacity(0.62)
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            previewArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            zoomControlsBar
            Divider()
            QuickImageFormatBar(options: $options, sourceUTI: sourceUTI, showsQualityDetails: false)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        #if os(macOS)
            .frame(minWidth: 680, idealWidth: 820, minHeight: 560, idealHeight: 680)
        #endif
        .task(id: sourceURL) {
            originalImage = nil
            originalBytes = 0
            convertedImage = nil
            metrics = nil
            previewFormat = nil
            errorMessage = nil
            isLoadingOriginal = true

            let snapshot = await ImageComparePreviewLoader.loadOriginal(sourceURL: sourceURL)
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
                let snapshot = try await ImageComparePreviewLoader.renderPreview(
                    sourceURL: sourceURL,
                    sourceUTI: sourceUTI,
                    spec: options.spec,
                    originalBytes: originalBytes
                )
                guard !Task.isCancelled else { return }
                convertedImage = snapshot.convertedImage
                metrics = snapshot.metrics
                previewFormat = snapshot.outputFormat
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

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sourceURL.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                headerSubtitle
            }
            Spacer()
            Button("Done", action: onDismiss)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var headerSubtitle: some View {
        if let metrics {
            HStack(spacing: 6) {
                Text("\(ByteFormat.string(metrics.originalBytes)) → \(ByteFormat.string(metrics.compressedBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if isUpdating {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
        } else if isLoadingOriginal || isUpdating {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Rendering preview…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if originalBytes > 0 {
            Text(ByteFormat.string(originalBytes))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    // MARK: - Interactive Split Preview

    @ViewBuilder private var previewArea: some View {
        if isLoadingOriginal {
            ProgressView("Loading image…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let originalImage {
            ZStack {
                splitCanvas(original: originalImage, converted: convertedImage ?? originalImage)
                    .padding(14)

                if convertedImage == nil && isUpdating {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Rendering preview…")
                            .font(.callout.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: .capsule)
                    .shadow(radius: 4)
                } else if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.orange.opacity(0.9), in: .capsule)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 22)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        } else {
            ContentUnavailableView(
                "Can't Compare Image",
                systemImage: "photo.on.rectangle",
                description: Text("The source image couldn't be read.")
            )
        }
    }

    private func splitCanvas(original: CGImage, converted: CGImage) -> some View {
        let aspect = CGFloat(original.width) / CGFloat(max(1, original.height))
        return GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let splitX = width * splitPosition

            ZStack(alignment: .leading) {
                imageLayer(converted)
                    .scaleEffect(zoom)
                    .offset(panOffset)

                imageLayer(original)
                    .scaleEffect(zoom)
                    .offset(panOffset)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: splitX)
                    }

                // Crisp vertical divider line.
                Rectangle()
                    .fill(.white)
                    .frame(width: 2)
                    .shadow(color: .black.opacity(0.45), radius: 2)
                    .offset(x: splitX - 1)
                    .accessibilityHidden(true)

                // Draggable circular split handle.
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.92))
                        .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 1))
                        .frame(width: 36, height: 36)
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.black)
                }
                .position(x: splitX, y: height / 2)
                .accessibilityHidden(true)
            }
            .overlay(alignment: .topLeading) {
                floatingPill(text: originalPillText, background: .black.opacity(0.62), showsSpinner: false)
            }
            .overlay(alignment: .topTrailing) {
                floatingPill(
                    text: convertedPillText,
                    background: convertedPillBackground,
                    showsSpinner: isUpdating && convertedImage != nil
                )
            }
            .clipShape(.rect(cornerRadius: 10))
            .contentShape(.rect)
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: { newSize in
                canvasSize = newSize
                panOffset = clampedPan(panOffset, in: newSize, zoom: zoom)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isCanvasFocused = true
                        let mode: DragMode
                        if let activeDragMode {
                            mode = activeDragMode
                        } else if zoom <= 1.0 || abs(value.startLocation.x - splitX) <= Self.dividerHitTolerance {
                            mode = .split
                            activeDragMode = .split
                        } else {
                            mode = .pan
                            activeDragMode = .pan
                            panDragOrigin = panOffset
                        }

                        switch mode {
                        case .split:
                            guard width > 0 else { return }
                            splitPosition = ImageCompareMetrics.clampSplit(value.location.x / width)
                        case .pan:
                            let proposed = CGSize(
                                width: panDragOrigin.width + value.translation.width,
                                height: panDragOrigin.height + value.translation.height
                            )
                            panOffset = clampedPan(proposed, in: proxy.size, zoom: zoom)
                        }
                    }
                    .onEnded { _ in
                        activeDragMode = nil
                    }
            )
            .focusable()
            .focused($isCanvasFocused)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { nudgeSplit(-1) }
            .onKeyPress(.rightArrow) { nudgeSplit(1) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Before and after image comparison")
            .accessibilityValue(
                "\(Int((splitPosition * 100).rounded())) percent original, \(Int(zoom.rounded()))× zoom"
            )
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    splitPosition = ImageCompareMetrics.clampSplit(splitPosition + Self.splitStep)
                case .decrement:
                    splitPosition = ImageCompareMetrics.clampSplit(splitPosition - Self.splitStep)
                @unknown default:
                    break
                }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
    }

    private func imageLayer(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }

    private func floatingPill(text: String, background: Color, showsSpinner: Bool) -> some View {
        HStack(spacing: 6) {
            if showsSpinner {
                ProgressView()
                    .controlSize(.mini)
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(background, in: .capsule)
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .padding(10)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Zoom Loupe Controls

    private var zoomControlsBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Self.zoomLevels, id: \.self) { level in
                    zoomPill(level)
                }
            }
            .sensoryFeedback(.selection, trigger: zoom)

            Spacer()

            if zoom > 1.0 {
                Text("Drag image to pan")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button {
                resetView()
            } label: {
                Label("Reset View", systemImage: "arrow.counterclockwise")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isViewModified)
            .accessibilityIdentifier("imageCompare.resetView")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func zoomPill(_ level: Double) -> some View {
        let isSelected = abs(zoom - level) < 0.01
        let label = "\(Int(level.rounded()))×"
        return Button {
            selectZoom(level)
        } label: {
            Text(label)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.1),
                            lineWidth: isSelected ? 1.5 : 1
                        )
                )
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zoom \(label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("imageCompare.zoom.\(Int(level.rounded()))x")
    }

    // MARK: - Helpers

    private func selectZoom(_ level: Double) {
        let clamped = ImageCompareMetrics.clampZoom(level)
        withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
            zoom = clamped
            panOffset = clampedPan(panOffset, in: canvasSize, zoom: clamped)
        }
    }

    private func resetView() {
        withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
            zoom = 1.0
            panOffset = .zero
            splitPosition = 0.5
        }
    }

    private func nudgeSplit(_ direction: Int) -> KeyPress.Result {
        withAnimation(Motion.animation(.smooth(duration: 0.15), reduceMotion: reduceMotion)) {
            splitPosition = ImageCompareMetrics.clampSplit(splitPosition + Double(direction) * Self.splitStep)
        }
        return .handled
    }

    private func clampedPan(_ offset: CGSize, in size: CGSize, zoom: Double) -> CGSize {
        guard zoom > 1.0, size.width > 0, size.height > 0 else { return .zero }
        let maxX = (size.width * (zoom - 1.0)) / 2.0
        let maxY = (size.height * (zoom - 1.0)) / 2.0
        return CGSize(
            width: min(maxX, max(-maxX, offset.width)),
            height: min(maxY, max(-maxY, offset.height))
        )
    }
}

// MARK: - Off-MainActor Preview Encoding & Decoding

private enum DragMode {
    case split
    case pan
}

private struct PreviewRequestKey: Equatable, Sendable {
    let sourceURL: URL
    let spec: ImageSpec
}

private struct OriginalSnapshot: Sendable {
    let image: CGImage
    let byteSize: Int64
}

private struct PreviewSnapshot: Sendable {
    let convertedImage: CGImage
    let metrics: ImageCompareMetrics
    let outputFormat: ImageOutputFormat
}

private enum ImageComparePreviewLoader {
    private static let maxPreviewPixel = 2400

    @concurrent
    static func loadOriginal(sourceURL: URL) async -> OriginalSnapshot? {
        guard sourceURL.isFileURL else { return nil }
        guard let image = decodeUprightImage(at: sourceURL, maxPixel: maxPreviewPixel) else { return nil }
        return OriginalSnapshot(image: image, byteSize: fileSize(at: sourceURL))
    }

    @concurrent
    static func renderPreview(
        sourceURL: URL,
        sourceUTI: String,
        spec: ImageSpec,
        originalBytes: Int64
    ) async throws -> PreviewSnapshot {
        try Task.checkCancellation()
        let resolvedFormat = spec.format.resolvedFormat(sourceUTI: sourceUTI)
        let ext = resolvedFormat.fileExtension ?? "heic"
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("image-compare-preview-\(UUID().uuidString)", isDirectory: true)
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
        let metrics = ImageCompareMetrics(
            originalBytes: exactOriginal,
            compressedBytes: exactCompressed
        )
        return PreviewSnapshot(
            convertedImage: decoded,
            metrics: metrics,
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
