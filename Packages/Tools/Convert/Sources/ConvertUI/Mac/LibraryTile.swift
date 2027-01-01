import AppCore
import AppServices
import AppUI
import Convert
import CoreGraphics
import LocalLibrary
import MediaEngine
import SwiftUI

#if os(macOS)
    import AppKit
#endif

/// A grid tile for a library item: loads its thumbnail, displays sharp studio badges, and speaks as one element.
struct LibraryTile: View {
    let item: VideoItem
    let state: MediaTileState
    let thumbnails: ThumbnailSource
    /// A preset chosen in the inspector for this video alone, when it isn't the header's.
    var presetOverride: String?
    /// "−58%": what converting would save, from `LibraryInsight.savingsBadge`.
    var savingsBadge: String?
    /// Live queue/conversion status for this item (`Queued`, `42%`, `Done`, `Failed`).
    var jobStatus: LibraryItemJobStatus? = nil

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var inset: CGFloat = 3.5
    @ScaledMetric(relativeTo: .body) private var focusWidth: CGFloat = 2
    @State private var image: CGImage?
    @State private var isHovered = false

    /// The poster to draw now: the one loaded for this tile, else one already in memory (a tile that scrolls back in
    /// has lost its state but not its poster, so it never flashes the placeholder).
    private var shownImage: CGImage? {
        image ?? (item.isAvailable ? thumbnails.cachedImage(for: item, maxPixel: Self.posterPixels) : nil)
    }

    /// The longer side asked of a poster: about 3x a phone's tile, 2x a Mac's.
    static let posterPixels = ThumbnailSource.posterPixels

    private var tileCornerRadius: CGFloat {
        density == .compact ? 8 : AppDesignTokens.tileCornerRadius
    }

    private var isRunningJob: Bool {
        if case .running = jobStatus { return true }
        return false
    }

    /// What loads a tile's poster again: the source and the edit state, not the size or name (those arrive later for
    /// Photos items and must not restart a poster that is half way in).
    private struct PosterKey: Hashable {
        let source: ItemSource
        let modified: Date?
        let isAvailable: Bool
    }

    private var topBadges: [String] {
        var labels = MediaBadge.ordered(item.badges).map(\.tileLabel)
        if labels.count < MediaTile.maxBadges,
            let resolution = ItemDescription.shortResolution(item),
            !labels.contains(resolution),
            !(resolution.hasPrefix("4K") && labels.contains("4K"))
        {
            labels.append(resolution)
        }
        if labels.count < MediaTile.maxBadges,
            let format = ItemDescription.formatLabel(item),
            !labels.contains(format)
        {
            labels.append(format)
        }
        return Array(labels.prefix(MediaTile.maxBadges))
    }

    private var sizeLabel: String {
        item.isSizePending ? "–" : ByteFormat.string(item.byteSize)
    }

    private var tileHelpText: String {
        [
            item.name,
            jobStatus?.shortBadgeText,
            ItemDescription.resolution(item),
            ItemDescription.formatLabel(item),
            item.isSizePending ? nil : ByteFormat.string(item.byteSize),
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    private var selectionColor: Color {
        #if os(macOS)
            Color(
                nsColor: state.isEmphasized
                    ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor)
        #else
            Color.accentColor.opacity(state.isEmphasized ? 1 : 0.5)
        #endif
    }

    private static var focusRingColor: Color {
        #if os(macOS)
            Color(nsColor: .keyboardFocusIndicatorColor)
        #else
            Color.accentColor
        #endif
    }

    private var plateOpacity: Double {
        if contrast == .increased || reduceTransparency { return 0.84 }
        return 0.60
    }

    var body: some View {
        let tileShape = RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
        let ringShape = RoundedRectangle(cornerRadius: tileCornerRadius + inset, style: .continuous)

        Rectangle()
            .fill(.quaternary)
            // Opaque underneath, so the selection colour doesn't tint a poster that hasn't loaded.
            .background(.background)
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay { poster }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [.clear, .black.opacity(reduceTransparency ? 0.56 : 0.40)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                HStack(alignment: .top, spacing: 4) {
                    if let jobStatus {
                        jobStatusPill(jobStatus)
                    } else {
                        badgeRow
                    }
                    Spacer(minLength: 4)
                    trailingTopBadge
                }
                .padding(6)
            }
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 4) {
                    if let presetOverride {
                        capsuleTag(presetOverride, tint: .accentColor)
                    } else if let duration = ItemDescription.duration(item) {
                        capsuleTag(duration)
                    }
                    Spacer(minLength: 4)
                    capsuleTag(sizeLabel, weight: .semibold)
                }
                .padding(.horizontal, 6)
                .padding(.bottom, isRunningJob ? 9 : 6)
            }
            .overlay(alignment: .bottom) {
                if case .running(let progress, _) = jobStatus {
                    runningProgressBar(progress)
                }
            }
            .clipShape(tileShape)
            .overlay {
                tileShape.strokeBorder(
                    isHovered && !state.isSelected
                        ? Color.primary.opacity(reduceTransparency ? 0.34 : 0.24)
                        : Color.primary.opacity(AppDesignTokens.hairlineOpacity),
                    lineWidth: isHovered && !state.isSelected ? 1.25 : 0.75
                )
            }
            .opacity(item.isAvailable ? 1 : 0.42)
            .background {
                if state.isSelected {
                    ringShape
                        .fill(selectionColor.opacity(reduceTransparency ? 0.28 : 0.16))
                        .padding(-inset)
                }
            }
            .overlay {
                if state.isSelected {
                    ringShape
                        .strokeBorder(selectionColor, lineWidth: 2.5)
                        .padding(-inset)
                } else if state.isFocused {
                    ringShape
                        .strokeBorder(Self.focusRingColor, lineWidth: focusWidth)
                        .padding(-inset)
                }
            }
            .scaleEffect(isHovered && !reduceMotion && item.isAvailable ? 1.015 : 1.0)
            .animation(Motion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: isHovered)
            .animation(Motion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: state.isSelected)
            .animation(Motion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion), value: jobStatus)
            .onHover { hovering in
                isHovered = hovering
            }
            // A re-read in place (same path, new file), a move or an edit loads the new poster. The blurry first image
            // is shown at once and replaced by the sharp one.
            .task(id: PosterKey(source: item.source, modified: item.modifiedDate, isAvailable: item.isAvailable)) {
                guard item.isAvailable else { return }
                if let cached = thumbnails.cachedImage(for: item, maxPixel: Self.posterPixels) {
                    image = cached
                    return
                }
                for await next in thumbnails.images(for: item, maxPixel: Self.posterPixels) { image = next }
            }
            .onAppear { if let id = item.photosIdentifier { thumbnails.prefetcher.tileAppeared(id: id) } }
            .onDisappear { if let id = item.photosIdentifier { thumbnails.prefetcher.tileDisappeared(id: id) } }
            .help(tileHelpText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                [
                    ItemDescription.accessibilityLabel(for: item),
                    jobStatus?.shortBadgeText,
                    presetOverride.map { "\($0) preset" },
                    savingsBadge.map { "could save \($0.dropFirst())" },
                ]
                .compactMap { $0 }.joined(separator: ", "))
    }

    @ViewBuilder private var poster: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: item.isImage ? "photo" : "film")
                .font(.title)
                .foregroundStyle(.secondary)
        }
    }

    private var badgeRow: some View {
        HStack(spacing: 3) {
            ForEach(topBadges, id: \.self) { badge in
                capsuleTag(badge, weight: .semibold)
            }
        }
    }

    @ViewBuilder private var trailingTopBadge: some View {
        if item.isAvailable, let savingsBadge, jobStatus == nil || jobStatus?.isActive == true {
            Text(savingsBadge)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.green.gradient, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                }
                .help("Converting could make this item \(savingsBadge.dropFirst()) smaller")
                .accessibilityHidden(true)
        } else if !item.isAvailable {
            Image(systemName: "exclamationmark.circle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.title3)
                .help("The file is missing or its drive isn't connected")
        }
    }

    @ViewBuilder
    private func jobStatusPill(_ status: LibraryItemJobStatus) -> some View {
        let pillTint: Color =
            switch status {
            case .queued: .orange
            case .running: .indigo
            case .completed: .green
            case .keptAsIs: .secondary
            case .failed: .red
            }

        HStack(spacing: 4) {
            switch status {
            case .queued:
                Image(systemName: "clock.fill")
                    .font(.caption2.weight(.semibold))
                Text("Queued")
            case .running(let progress, _):
                let clamped = max(0, min(1, progress))
                ProgressView(value: clamped)
                    .progressViewStyle(.circular)
                    .controlSize(.mini)
                    .tint(.white)
                Text("\(Int((clamped * 100).rounded()))%")
                    .monospacedDigit()
            case .completed(let savedBytes):
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2.weight(.semibold))
                Text(savedBytes > 0 ? "−\(ByteFormat.string(savedBytes))" : "Done")
                    .monospacedDigit()
            case .keptAsIs:
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.semibold))
                Text("Kept")
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                Text("Failed")
            }
        }
        .font(.caption2.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background {
            if case .running = status {
                Capsule().fill(
                    LinearGradient(
                        colors: [
                            Color.blue.opacity(reduceTransparency ? 0.94 : 0.84),
                            Color.indigo.opacity(reduceTransparency ? 0.94 : 0.84),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            } else if case .keptAsIs = status {
                Capsule().fill(.black.opacity(reduceTransparency ? 0.88 : 0.72))
            } else {
                Capsule().fill(pillTint.opacity(reduceTransparency ? 0.94 : 0.84))
            }
        }
        .background {
            if !reduceTransparency {
                Capsule().fill(.ultraThinMaterial)
            }
        }
        .overlay {
            Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
        .accessibilityHidden(true)
    }

    private func runningProgressBar(_ progress: Double) -> some View {
        let clamped = max(0, min(1, progress))
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(.black.opacity(reduceTransparency ? 0.56 : 0.34))
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.blue, .indigo],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(4, proxy.size.width * clamped))
                    .animation(
                        Motion.animation(.snappy(duration: 0.2), reduceMotion: reduceMotion),
                        value: clamped
                    )
            }
        }
        .frame(height: 3.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func capsuleTag(_ text: String, tint: Color? = nil, weight: Font.Weight = .medium) -> some View {
        Text(text)
            .font(.caption2.weight(weight))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                if let tint {
                    Capsule().fill(tint.opacity(reduceTransparency ? 0.92 : 0.78))
                } else {
                    Capsule().fill(.black.opacity(plateOpacity))
                }
            }
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
            }
    }
}

/// A tile redraws only when what it shows changed: the item, its selection state or its badges. (The thumbnail source
/// is one shared object for the app's life.)
extension LibraryTile: @MainActor Equatable {
    static func == (left: LibraryTile, right: LibraryTile) -> Bool {
        left.item == right.item && left.state == right.state && left.presetOverride == right.presetOverride
            && left.savingsBadge == right.savingsBadge && left.jobStatus == right.jobStatus
    }
}

/// How an item is described in text.
enum ItemDescription {
    static func date(_ item: VideoItem) -> String? {
        item.captureDate?.formatted(date: .abbreviated, time: .omitted)
    }

    static func resolution(_ item: VideoItem) -> String? {
        let width = Int(item.pixelSize.width)
        let height = Int(item.pixelSize.height)
        return width > 0 && height > 0 ? "\(width)×\(height)" : nil
    }

    /// Compact resolution label for tiles and summary pills ("4K60", "1080p", "12 MP").
    static func shortResolution(_ item: VideoItem) -> String? {
        if item.isImage {
            guard item.pixelSize.width > 0, item.pixelSize.height > 0 else { return nil }
            let mp = item.megapixels
            return mp >= 1
                ? "\(mp.formatted(.number.precision(.fractionLength(0...1)))) MP"
                : resolution(item)
        }
        let quality = QualityBucket(item: item)
        guard quality != .unknown, quality != .other else { return nil }
        return quality.title
    }

    /// Short codec or image format label ("HEVC", "H.264", "ProRes", "HEIC", "PNG") without touching disk.
    static func formatLabel(_ item: VideoItem) -> String? {
        if item.isImage {
            let format = ImageOutputFormat.keepOriginal.resolvedFormat(sourceUTI: item.imageSourceUTI)
            return format.title
        }
        guard let family = CodecFamily.known(for: item), family != .other else { return nil }
        return family.title
    }

    static func frameRate(_ item: VideoItem) -> String? {
        item.frameRate > 0 ? "\(Int(item.frameRate.rounded())) fps" : nil
    }

    static func duration(_ item: VideoItem) -> String? {
        guard item.duration > 0 else { return nil }
        let pattern: Duration.TimeFormatStyle.Pattern = item.duration >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(item.duration.rounded()).formatted(.time(pattern: pattern))
    }

    /// "17 Aug 2026 · 12 MP · 4032×3024" for images, or "17 Aug 2026 · 3840×2160 · 30 fps · 0:42" for videos.
    static func details(_ item: VideoItem) -> String {
        if item.isImage {
            let mp =
                item.pixelSize.width > 0 && item.pixelSize.height > 0
                ? "\(item.megapixels.formatted(.number.precision(.fractionLength(0...1)))) MP" : nil
            return [date(item), mp, resolution(item)].compactMap { $0 }.joined(separator: " · ")
        }
        return [date(item), resolution(item), frameRate(item), duration(item)].compactMap { $0 }.joined(
            separator: " · ")
    }

    static func accessibilityLabel(for item: VideoItem) -> String {
        var parts = [item.name]
        if let res = resolution(item) { parts.append(res) }
        if let format = formatLabel(item) { parts.append(format) }
        parts.append(item.isSizePending ? "size pending" : ByteFormat.string(item.byteSize))
        parts += MediaBadge.ordered(item.badges).map(\.displayName)
        parts += [date(item), duration(item)].compactMap { $0 }
        if !item.isAvailable { parts.append("missing") }
        return parts.joined(separator: ", ")
    }
}
