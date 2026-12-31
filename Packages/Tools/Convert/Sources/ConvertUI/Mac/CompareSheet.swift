#if os(macOS)
    import AppCore
    import AppUI
    import Convert
    import SwiftUI

    /// A finished conversion to compare.
    struct CompareTarget: Identifiable {
        let job: Job
        let outcome: JobOutcome
        var id: UUID { job.id }

        /// The file the conversion read; it may be in the Trash now if the conversion replaced it.
        var original: URL { outcome.source ?? job.source }
        var title: String { outcome.output.lastPathComponent }
    }

    private enum CompareViewMode: String, CaseIterable, Identifiable {
        case splitSlider = "Split Slider"
        case sideBySide = "Side by Side"

        var id: Self { self }
    }

    /// The original and the converted frame with an interactive split slider or side-by-side layout, as a Quick Look
    /// panel: Space on a finished video opens it and Escape closes it.
    struct CompareSheet: View {
        let target: CompareTarget
        @Environment(\.dismiss) private var dismiss
        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var before: CGImage?
        @State private var after: CGImage?
        @State private var isLoading = true
        @State private var videoDuration: Double?
        @State private var scrubSeconds: Double = 0
        @State private var viewMode: CompareViewMode = .splitSlider
        @State private var splitFraction: CGFloat = 0.5

        private var isImage: Bool {
            ConvertTool.isImageJob(target.job.toolID)
        }

        private var metrics: StudioBeforeAfterMetrics {
            let hasSizes = target.outcome.bytesBefore > 0
            return StudioBeforeAfterMetrics(
                beforeLabel: "Original",
                afterLabel: "Converted",
                beforeByteSize: hasSizes ? target.outcome.bytesBefore : nil,
                afterByteSize: hasSizes ? target.outcome.bytesAfter : nil,
                beforeDimensions: before.map { "\($0.width)×\($0.height)" },
                afterDimensions: after.map { "\($0.width)×\($0.height)" }
            )
        }

        var body: some View {
            VStack(spacing: 0) {
                headerBar
                Divider()
                Group {
                    if isLoading {
                        ProgressView("Reading frames…")
                    } else if let after {
                        comparisonContent(after: after)
                    } else {
                        ContentUnavailableView(
                            "Can't Compare",
                            systemImage: isImage ? "photo.on.rectangle" : "film",
                            description: Text("The converted item couldn't be read.")
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 700, minHeight: 480)
            // Space closes it as it does Quick Look.
            .onKeyPress(.space) {
                dismiss()
                return .handled
            }
            .task(id: target.id) {
                before = nil
                after = nil
                isLoading = true
                splitFraction = 0.5
                viewMode = .splitSlider
                let dur = await CompareFrames.duration(of: target.outcome.output)
                videoDuration = dur
                let initialTime = dur.map { CompareSplit.frameTime(duration: $0) } ?? 0
                scrubSeconds = initialTime
                async let original = CompareFrames.frame(of: target.original, at: dur != nil ? initialTime : nil)
                async let converted = CompareFrames.frame(
                    of: target.outcome.output, at: dur != nil ? initialTime : nil
                )
                before = await original
                after = await converted
                isLoading = false
            }
            .task(id: scrubSeconds) {
                guard let dur = videoDuration, dur > 0, !isLoading else { return }
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
                async let original = CompareFrames.frame(of: target.original, at: scrubSeconds)
                async let converted = CompareFrames.frame(of: target.outcome.output, at: scrubSeconds)
                let (b, a) = await (original, converted)
                if !Task.isCancelled {
                    if let b { before = b }
                    if let a { after = a }
                }
            }
        }

        private var headerBar: some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(ActivityText.sizeChange(target.outcome))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                if before != nil {
                    Picker("Comparison Mode", selection: $viewMode) {
                        ForEach(CompareViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                    .help("Switch between interactive Split Slider and Side by Side comparison")
                    .accessibilityLabel("Comparison Mode")
                    .onChange(of: viewMode) { _, _ in
                        StudioHaptics.selection()
                    }
                }
                ReportBadge(outcome: target.outcome)
                SavingsBadge(before: target.outcome.bytesBefore, after: target.outcome.bytesAfter)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close comparison (Esc or Space)")
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 4)
        }

        @ViewBuilder
        private func comparisonContent(after: CGImage) -> some View {
            VStack(spacing: density == .compact ? 10 : 12) {
                if viewMode == .sideBySide, let before {
                    sideBySideView(before: before, after: after)
                } else {
                    BeforeAfterSlider(
                        before: before,
                        after: after,
                        splitFraction: $splitFraction,
                        metrics: metrics,
                        allowsZoom: true,
                        showsCheckerboard: isImage
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if let videoDuration, videoDuration > 0.2 {
                    scrubberBar(duration: videoDuration)
                }

                if before == nil {
                    StatusLabel(
                        "The original isn't where it was, so only the converted frame is shown.",
                        systemImage: "info.circle",
                        tint: .secondary
                    )
                    .font(.caption)
                    .padding(.horizontal, density.cardPadding)
                    .padding(.vertical, density.rowVerticalPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                }
            }
            .padding(density.cardPadding)
            .animation(
                reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84),
                value: viewMode
            )
        }

        private func sideBySideView(before: CGImage, after: CGImage) -> some View {
            VStack(spacing: 10) {
                HStack(spacing: density.gridSpacing) {
                    sideBySidePane(
                        image: before,
                        label: metrics.beforeLabel,
                        dimensions: metrics.beforeDimensions,
                        byteSize: metrics.beforeByteSize,
                        tint: nil
                    )
                    sideBySidePane(
                        image: after,
                        label: metrics.afterLabel,
                        dimensions: metrics.afterDimensions,
                        byteSize: metrics.afterByteSize,
                        tint: metrics.isReduction ? .green : nil
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let summary = metrics.deltaSummaryText {
                    HStack(spacing: 6) {
                        if metrics.isReduction {
                            Image(systemName: "arrow.down.right")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.green)
                                .accessibilityHidden(true)
                        }
                        Text(summary)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(metrics.isReduction ? Color.green : Color.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .studioGlassSurface(cornerRadius: 999, tint: metrics.isReduction ? .green : nil)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("File size change: \(summary)")
                }
            }
        }

        private func sideBySidePane(
            image: CGImage,
            label: String,
            dimensions: String?,
            byteSize: Int64?,
            tint: Color?
        ) -> some View {
            let cornerRadius = density.cardCornerRadius
            let paneAccessibilityLabel = dimensions.map { "\(label) frame, \($0)" } ?? "\(label) frame"
            return StudioComparisonImageLayer(
                image: image,
                placeholderSystemImage: isImage ? "photo" : "film",
                showsCheckerboard: isImage
            )
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let dimensions {
                        Text(dimensions)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let byteSize, byteSize > 0 {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(ByteFormat.string(byteSize))
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(tint ?? .secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .studioGlassSurface(cornerRadius: 999, tint: tint)
                .shadow(color: .black.opacity(reduceTransparency ? 0.06 : 0.14), radius: 6, y: 2)
                .padding(10)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .studioGlassSurface(cornerRadius: cornerRadius, tint: tint)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(paneAccessibilityLabel)
        }

        private func scrubberBar(duration: Double) -> some View {
            HStack(spacing: 10) {
                Button {
                    StudioHaptics.selection()
                    scrubSeconds = max(0, scrubSeconds - 1)
                } label: {
                    Image(systemName: "backward.frame")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(scrubSeconds <= 0.01)
                .help("Step back 1 second")
                .accessibilityLabel("Step back 1 second")

                Text(formatTimestamp(scrubSeconds))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 46, alignment: .trailing)

                Slider(value: $scrubSeconds, in: 0...duration)
                    .accessibilityLabel("Video timestamp")
                    .accessibilityValue("\(formatTimestamp(scrubSeconds)) of \(formatTimestamp(duration))")

                Text(formatTimestamp(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 46, alignment: .leading)

                Button {
                    StudioHaptics.selection()
                    scrubSeconds = min(duration, scrubSeconds + 1)
                } label: {
                    Image(systemName: "forward.frame")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .disabled(scrubSeconds >= duration - 0.01)
                .help("Step forward 1 second")
                .accessibilityLabel("Step forward 1 second")
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
        }

        private func formatTimestamp(_ seconds: Double) -> String {
            let whole = max(0, Int(seconds))
            let tenths = max(0, Int(((seconds - Double(whole)) * 10).rounded(.down))) % 10
            return String(format: "%d:%02d.%d", whole / 60, whole % 60, tenths)
        }
    }

    /// Two frames with a draggable divider: the original to its left, the converted one to its right. Arrow keys and
    /// VoiceOver's adjust gestures move it too.
    struct BeforeAfterSlider: View {
        let before: CGImage?
        let after: CGImage
        private let externalSplit: Binding<CGFloat>?
        private let customMetrics: StudioBeforeAfterMetrics?
        private let allowsZoom: Bool
        private let showsCheckerboard: Bool

        @Environment(\.studioDensity) private var density

        init(
            before: CGImage?,
            after: CGImage,
            splitFraction: Binding<CGFloat>? = nil,
            metrics: StudioBeforeAfterMetrics? = nil,
            allowsZoom: Bool = false,
            showsCheckerboard: Bool = false
        ) {
            self.before = before
            self.after = after
            self.externalSplit = splitFraction
            self.customMetrics = metrics
            self.allowsZoom = allowsZoom
            self.showsCheckerboard = showsCheckerboard
        }

        private var aspect: CGFloat {
            CGFloat(after.width) / CGFloat(max(1, after.height))
        }

        private var resolvedMetrics: StudioBeforeAfterMetrics {
            customMetrics
                ?? StudioBeforeAfterMetrics(
                    beforeLabel: "Original",
                    afterLabel: "Converted",
                    beforeDimensions: before.map { "\($0.width)×\($0.height)" },
                    afterDimensions: "\(after.width)×\(after.height)"
                )
        }

        var body: some View {
            Group {
                if let before {
                    if let externalSplit {
                        StudioBeforeAfterSlider(
                            splitFraction: externalSplit,
                            metrics: resolvedMetrics,
                            allowsZoom: allowsZoom
                        ) {
                            StudioComparisonImageLayer(
                                image: before,
                                placeholderSystemImage: "photo",
                                showsCheckerboard: showsCheckerboard
                            )
                        } after: {
                            StudioComparisonImageLayer(
                                image: after,
                                placeholderSystemImage: "photo",
                                showsCheckerboard: showsCheckerboard
                            )
                        }
                    } else {
                        StudioBeforeAfterSlider(
                            initialSplitFraction: 0.5,
                            metrics: resolvedMetrics,
                            allowsZoom: allowsZoom
                        ) {
                            StudioComparisonImageLayer(
                                image: before,
                                placeholderSystemImage: "photo",
                                showsCheckerboard: showsCheckerboard
                            )
                        } after: {
                            StudioComparisonImageLayer(
                                image: after,
                                placeholderSystemImage: "photo",
                                showsCheckerboard: showsCheckerboard
                            )
                        }
                    }
                } else {
                    singleAfterFrame
                }
            }
            .aspectRatio(aspect, contentMode: .fit)
        }

        private var singleAfterFrame: some View {
            let cornerRadius = density.cardCornerRadius
            return StudioComparisonImageLayer(
                image: after,
                placeholderSystemImage: "photo",
                showsCheckerboard: showsCheckerboard
            )
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 5) {
                    Text(resolvedMetrics.afterLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let dimensions = resolvedMetrics.afterDimensions {
                        Text(dimensions)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .studioGlassSurface(cornerRadius: 999)
                .padding(10)
                .accessibilityHidden(true)
            }
            .overlay(alignment: .bottom) {
                if let summary = resolvedMetrics.deltaSummaryText {
                    Text(summary)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(resolvedMetrics.isReduction ? Color.green : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .studioGlassSurface(cornerRadius: 999, tint: resolvedMetrics.isReduction ? .green : nil)
                        .padding(.bottom, 10)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .studioGlassSurface(cornerRadius: cornerRadius)
            .accessibilityLabel("Converted frame")
        }
    }
#endif
