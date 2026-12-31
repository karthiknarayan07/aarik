import CoreGraphics
import Foundation
import SwiftUI

/// Summary metadata displayed around a before-and-after comparison canvas.
public struct StudioBeforeAfterMetrics: Equatable, Sendable {
    public let beforeLabel: String
    public let afterLabel: String
    public let beforeByteSize: Int64?
    public let afterByteSize: Int64?
    public let beforeDimensions: String?
    public let afterDimensions: String?

    public init(
        beforeLabel: String = "Before",
        afterLabel: String = "After",
        beforeByteSize: Int64? = nil,
        afterByteSize: Int64? = nil,
        beforeDimensions: String? = nil,
        afterDimensions: String? = nil
    ) {
        self.beforeLabel = beforeLabel
        self.afterLabel = afterLabel
        self.beforeByteSize = beforeByteSize
        self.afterByteSize = afterByteSize
        self.beforeDimensions = beforeDimensions
        self.afterDimensions = afterDimensions
    }

    /// Bytes saved (`before - after`) when both sizes are valid; negative when the output grew.
    public var savingsBytes: Int64? {
        guard let before = beforeByteSize, let after = afterByteSize, before > 0, after >= 0 else {
            return nil
        }
        return before - after
    }

    /// Signed percentage change from before to after (negative when smaller, positive when larger, zero when equal).
    public var savingsPercent: Int? {
        guard let before = beforeByteSize, let after = afterByteSize, before > 0, after >= 0 else {
            return nil
        }
        let raw = ((Double(after) - Double(before)) / Double(before)) * 100.0
        guard raw.isFinite else {
            return nil
        }
        return Int(min(max(raw.rounded(), -100.0), 999_999.0))
    }

    /// Whether the after result is strictly smaller in bytes than the before input.
    public var isReduction: Bool {
        guard let savingsBytes else {
            return false
        }
        return savingsBytes > 0
    }

    /// Formatted comparison summary such as `"12.4 MB → 3.1 MB (−75%)"`, or dimensions if sizes are absent.
    public var deltaSummaryText: String? {
        if let before = beforeByteSize,
            let after = afterByteSize,
            let percent = savingsPercent
        {
            let beforeText = ByteCountFormatter.string(fromByteCount: before, countStyle: .file)
            let afterText = ByteCountFormatter.string(fromByteCount: after, countStyle: .file)
            let percentText: String
            if percent < 0 {
                percentText = "−\(abs(percent))%"
            } else if percent > 0 {
                percentText = "+\(percent)%"
            } else {
                percentText = "0%"
            }
            return "\(beforeText) → \(afterText) (\(percentText))"
        }

        if let beforeDimensions,
            !beforeDimensions.isEmpty,
            let afterDimensions,
            !afterDimensions.isEmpty
        {
            return "\(beforeDimensions) → \(afterDimensions)"
        }

        return nil
    }
}

/// Pure geometry, clamping, and accessibility helpers for `StudioBeforeAfterSlider`.
public enum StudioBeforeAfterMath: Sendable {
    public static let defaultMinFraction: CGFloat = 0.04
    public static let defaultMaxFraction: CGFloat = 0.96
    public static let minZoomScale: CGFloat = 1.0
    public static let maxZoomScale: CGFloat = 4.0

    /// Clamps a split fraction within `[minFraction, maxFraction]`, safely handling non-finite inputs.
    public static func clampedFraction(
        _ value: CGFloat,
        min minFraction: CGFloat = defaultMinFraction,
        max maxFraction: CGFloat = defaultMaxFraction
    ) -> CGFloat {
        let lower = Swift.min(minFraction, maxFraction)
        let upper = Swift.max(minFraction, maxFraction)
        if value.isNaN {
            return Swift.min(Swift.max(0.5, lower), upper)
        }
        if value == .infinity {
            return upper
        }
        if value == -.infinity {
            return lower
        }
        return Swift.min(Swift.max(value, lower), upper)
    }

    /// Converts a horizontal drag location into a clamped split fraction, returning `0.5` when `totalWidth <= 0`.
    public static func fraction(forDragX x: CGFloat, totalWidth: CGFloat) -> CGFloat {
        guard totalWidth.isFinite, totalWidth > 0, x.isFinite else {
            return 0.5
        }
        return clampedFraction(x / totalWidth)
    }

    /// Applies an incremental step (for VoiceOver and keyboard arrows) and clamps to the valid split range.
    public static func steppedFraction(from current: CGFloat, delta: CGFloat) -> CGFloat {
        guard current.isFinite, delta.isFinite else {
            return 0.5
        }
        return clampedFraction(current + delta)
    }

    /// Clamps a comparison canvas zoom scale to `1.0...4.0`, defaulting to `1.0` for non-finite inputs.
    public static func zoomScale(clamping value: CGFloat) -> CGFloat {
        guard value.isFinite else {
            return minZoomScale
        }
        return Swift.min(Swift.max(value, minZoomScale), maxZoomScale)
    }

    /// Computes opacity for the top-leading badge so it softens when the divider approaches the left edge.
    public static func leadingBadgeOpacity(forSplitFraction fraction: CGFloat) -> Double {
        let clamped = clampedFraction(fraction)
        let fadeStart: CGFloat = 0.26
        let minOpacity: Double = 0.25
        guard clamped < fadeStart else {
            return 1.0
        }
        let span = max(0.001, fadeStart - defaultMinFraction)
        let progress = Double((clamped - defaultMinFraction) / span)
        return minOpacity + (1.0 - minOpacity) * min(max(progress, 0.0), 1.0)
    }

    /// Computes opacity for the top-trailing badge so it softens when the divider approaches the right edge.
    public static func trailingBadgeOpacity(forSplitFraction fraction: CGFloat) -> Double {
        let clamped = clampedFraction(fraction)
        let fadeStart: CGFloat = 0.74
        let minOpacity: Double = 0.25
        guard clamped > fadeStart else {
            return 1.0
        }
        let span = max(0.001, defaultMaxFraction - fadeStart)
        let progress = Double((defaultMaxFraction - clamped) / span)
        return minOpacity + (1.0 - minOpacity) * min(max(progress, 0.0), 1.0)
    }

    /// Returns whether a drag step crossed the `0.5` center detent in either direction.
    public static func crossedCenterDetent(from previous: CGFloat, to current: CGFloat) -> Bool {
        guard previous.isFinite, current.isFinite else {
            return false
        }
        return (previous < 0.5 && current >= 0.5) || (previous > 0.5 && current <= 0.5)
    }
}

/// Interactive split-screen before-and-after comparison frame with Liquid Glass chrome and accessibility support.
public struct StudioBeforeAfterSlider<BeforeContent: View, AfterContent: View>: View {
    @Binding public var splitFraction: CGFloat
    public let metrics: StudioBeforeAfterMetrics
    public let allowsZoom: Bool
    private let before: BeforeContent
    private let after: AfterContent

    private let usesExternalBinding: Bool
    @State private var internalSplitFraction: CGFloat
    @State private var zoomScale: CGFloat = 1.0
    @State private var isDragging = false
    @State private var previousDragFraction: CGFloat?

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static var accessibilityStep: CGFloat { 0.05 }

    /// Creates a comparison slider synchronized with an external split fraction binding.
    public init(
        splitFraction: Binding<CGFloat>,
        metrics: StudioBeforeAfterMetrics = StudioBeforeAfterMetrics(),
        allowsZoom: Bool = false,
        @ViewBuilder before: () -> BeforeContent,
        @ViewBuilder after: () -> AfterContent
    ) {
        self._splitFraction = splitFraction
        self.usesExternalBinding = true
        self._internalSplitFraction = State(
            initialValue: StudioBeforeAfterMath.clampedFraction(splitFraction.wrappedValue)
        )
        self.metrics = metrics
        self.allowsZoom = allowsZoom
        self.before = before()
        self.after = after()
    }

    /// Creates a self-managed comparison slider starting at `initialSplitFraction` (defaults to `0.5`).
    public init(
        initialSplitFraction: CGFloat = 0.5,
        metrics: StudioBeforeAfterMetrics = StudioBeforeAfterMetrics(),
        allowsZoom: Bool = false,
        @ViewBuilder before: () -> BeforeContent,
        @ViewBuilder after: () -> AfterContent
    ) {
        let clamped = StudioBeforeAfterMath.clampedFraction(initialSplitFraction)
        self._splitFraction = .constant(clamped)
        self.usesExternalBinding = false
        self._internalSplitFraction = State(initialValue: clamped)
        self.metrics = metrics
        self.allowsZoom = allowsZoom
        self.before = before()
        self.after = after()
    }

    private var activeSplitFraction: CGFloat {
        StudioBeforeAfterMath.clampedFraction(usesExternalBinding ? splitFraction : internalSplitFraction)
    }

    private var effectiveZoomScale: CGFloat {
        allowsZoom ? StudioBeforeAfterMath.zoomScale(clamping: zoomScale) : 1.0
    }

    public var body: some View {
        let cornerRadius = density.cardCornerRadius
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let fraction = activeSplitFraction
            let splitX = width * fraction

            ZStack {
                ZStack(alignment: .leading) {
                    after
                        .frame(width: width, height: height)
                        .scaleEffect(effectiveZoomScale)
                        .clipped()

                    before
                        .frame(width: width, height: height)
                        .scaleEffect(effectiveZoomScale)
                        .clipped()
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: max(0, splitX))
                        }

                    Rectangle()
                        .fill(.white.opacity(reduceTransparency ? 0.95 : 0.9))
                        .frame(width: 1.5, height: height)
                        .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 0)
                        .offset(x: splitX - 0.75)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    dragHandle
                        .position(x: splitX, y: height / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
                .gesture(splitDragGesture(totalWidth: width))
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        resetSplitToCenter()
                    }
                )
            }
            .overlay(alignment: .topLeading) {
                cornerBadge(
                    label: metrics.beforeLabel,
                    dimensions: metrics.beforeDimensions,
                    opacity: StudioBeforeAfterMath.leadingBadgeOpacity(forSplitFraction: fraction)
                )
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                cornerBadge(
                    label: metrics.afterLabel,
                    dimensions: metrics.afterDimensions,
                    opacity: StudioBeforeAfterMath.trailingBadgeOpacity(forSplitFraction: fraction)
                )
                .padding(10)
            }
            .overlay(alignment: .bottom) {
                if metrics.deltaSummaryText != nil || allowsZoom {
                    bottomOverlayBar
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                }
            }
        }
        .clipShape(shape)
        .studioGlassSurface(cornerRadius: cornerRadius)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            nudgeSplit(by: -Self.accessibilityStep)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            nudgeSplit(by: Self.accessibilityStep)
            return .handled
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Before and after comparison")
        .accessibilityValue("\(Int((activeSplitFraction * 100).rounded())) percent before")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                nudgeSplit(by: Self.accessibilityStep)
            case .decrement:
                nudgeSplit(by: -Self.accessibilityStep)
            @unknown default:
                break
            }
        }
    }

    private var dragHandle: some View {
        let size: CGFloat = density == .compact ? 32 : 36
        return Image(systemName: "arrow.left.and.right")
            .font(.system(size: density == .compact ? 12 : 14, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .studioGlassSurface(cornerRadius: size / 2, interactive: true)
            .shadow(
                color: .black.opacity(reduceTransparency ? 0.16 : 0.28),
                radius: isDragging ? 8 : 5,
                y: 2
            )
            .scaleEffect(isDragging && !reduceMotion ? 1.08 : 1.0)
            .animation(
                reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78),
                value: isDragging
            )
    }

    private func cornerBadge(label: String, dimensions: String?, opacity: Double) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let dimensions, !dimensions.isEmpty {
                Text(dimensions)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .studioGlassSurface(cornerRadius: 999)
        .shadow(color: .black.opacity(reduceTransparency ? 0.06 : 0.14), radius: 6, y: 2)
        .opacity(opacity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: opacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bottomOverlayBar: some View {
        HStack(spacing: 8) {
            if let summary = metrics.deltaSummaryText {
                deltaPill(summary)
            }

            if allowsZoom {
                zoomControlPill
            }
        }
    }

    private func deltaPill(_ summary: String) -> some View {
        HStack(spacing: 5) {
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
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .studioGlassSurface(cornerRadius: 999, tint: metrics.isReduction ? .green : nil)
        .shadow(color: .black.opacity(reduceTransparency ? 0.06 : 0.14), radius: 8, y: 2)
    }

    private var zoomControlPill: some View {
        HStack(spacing: 4) {
            zoomButton(scale: 1.0, label: "1×")
            zoomButton(scale: 2.0, label: "2×")
        }
        .padding(3)
        .studioGlassSurface(cornerRadius: 999)
        .shadow(color: .black.opacity(reduceTransparency ? 0.06 : 0.14), radius: 8, y: 2)
    }

    private func zoomButton(scale: CGFloat, label: String) -> some View {
        let isSelected = abs(effectiveZoomScale - scale) < 0.01
        return Button {
            StudioHaptics.selection()
            let clamped = StudioBeforeAfterMath.zoomScale(clamping: scale)
            if reduceMotion {
                zoomScale = clamped
            } else {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                    zoomScale = clamped
                }
            }
        } label: {
            Text(label)
                .font(.caption.monospacedDigit().weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.primary.opacity(reduceTransparency ? 0.18 : 0.12))
                    }
                }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityLabel("Zoom \(label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func splitDragGesture(totalWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let next = StudioBeforeAfterMath.fraction(forDragX: value.location.x, totalWidth: totalWidth)
                if let previous = previousDragFraction,
                    StudioBeforeAfterMath.crossedCenterDetent(from: previous, to: next)
                {
                    StudioHaptics.selection()
                }
                previousDragFraction = next
                isDragging = true
                setSplitFraction(next)
            }
            .onEnded { _ in
                previousDragFraction = nil
                isDragging = false
            }
    }

    private func setSplitFraction(_ newValue: CGFloat) {
        let clamped = StudioBeforeAfterMath.clampedFraction(newValue)
        if usesExternalBinding {
            splitFraction = clamped
        } else {
            internalSplitFraction = clamped
        }
    }

    private func nudgeSplit(by delta: CGFloat) {
        let updated = StudioBeforeAfterMath.steppedFraction(from: activeSplitFraction, delta: delta)
        if reduceMotion {
            setSplitFraction(updated)
        } else {
            withAnimation(.easeOut(duration: 0.12)) {
                setSplitFraction(updated)
            }
        }
    }

    private func resetSplitToCenter() {
        StudioHaptics.selection()
        if reduceMotion {
            setSplitFraction(0.5)
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                setSplitFraction(0.5)
            }
        }
    }
}

/// Platform-safe image layer scaled to fit over a crisp checkerboard backdrop for transparent assets.
public struct StudioComparisonImageLayer: View {
    public let image: CGImage?
    public let placeholderSystemImage: String
    public let showsCheckerboard: Bool
    public let checkerboardTileSize: CGFloat

    public init(
        image: CGImage?,
        placeholderSystemImage: String = "photo",
        showsCheckerboard: Bool = true,
        checkerboardTileSize: CGFloat = 12
    ) {
        self.image = image
        self.placeholderSystemImage = placeholderSystemImage
        self.showsCheckerboard = showsCheckerboard
        self.checkerboardTileSize = checkerboardTileSize
    }

    public var body: some View {
        ZStack {
            if showsCheckerboard {
                StudioCheckerboardBackground(tileSize: checkerboardTileSize)
                    .accessibilityHidden(true)
            }

            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: placeholderSystemImage)
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StudioCheckerboardBackground: View {
    let tileSize: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let safeTile = max(4, tileSize)
        let lightTile = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.04)
        let darkTile = colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)

        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(lightTile))
            let columns = Int(ceil(size.width / safeTile))
            let rows = Int(ceil(size.height / safeTile))
            var darkPath = Path()
            for row in 0..<rows {
                for col in 0..<columns where (row + col).isMultiple(of: 2) {
                    let rect = CGRect(
                        x: CGFloat(col) * safeTile,
                        y: CGFloat(row) * safeTile,
                        width: safeTile,
                        height: safeTile
                    )
                    darkPath.addRect(rect)
                }
            }
            context.fill(darkPath, with: .color(darkTile))
        }
    }
}
