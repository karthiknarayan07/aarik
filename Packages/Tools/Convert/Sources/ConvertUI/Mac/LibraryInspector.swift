#if os(macOS)
    import AppCore
    import AppServices
    import AppUI
    import Convert
    import LocalLibrary
    import SwiftUI

    /// The inspector: nothing selected, one item, or several.
    struct LibraryInspector: View {
        @Bindable var model: ConvertModel

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            if model.isPhotosPage {
                PhotosInspector(model: model)
            } else {
                localInspector
            }
        }

        @ViewBuilder private var localInspector: some View {
            let items = model.selection?.showsLibrary == true ? model.selectedItems : []
            let images = items.filter(\.isImage)
            let videos = items.filter(\.isVideo)
            let prediction: LibraryInsight.Prediction? =
                model.videoActionOptions.mode == .convert
                ? LibraryInsight.prediction(
                    for: items, preset: model.effectivePreset(for:), imageSpec: model.imageAdvanced.spec)
                : nil

            if items.isEmpty {
                EmptyState(
                    "No Selection", systemImage: "rectangle.dashed",
                    message: "Select videos or images to see what converting them would save."
                )
                .padding(density.cardPadding)
            } else {
                Form {
                    if items.count == 1 {
                        Section {
                            ItemSummaryHeader(
                                item: items[0],
                                thumbnails: model.thumbnailSource,
                                prediction: prediction,
                                presetName: model.selectionPreset?.displayName
                            )
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }
                    } else {
                        Section {
                            MultiSelectionSummaryCard(
                                totalCount: items.count,
                                videoCount: videos.count,
                                imageCount: images.count,
                                totalBytes: items.reduce(0) { $0 + $1.byteSize },
                                prediction: prediction,
                                presetName: model.selectionPreset?.displayName
                            )
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }
                    }

                    if let prediction {
                        Section {
                            PredictedSavingsGauge(
                                prediction: prediction, presetName: model.selectionPreset?.displayName)
                        }
                    }

                    if !images.isEmpty {
                        ImageInspectorSection(
                            options: $model.imageAdvanced,
                            singleItem: items.count == 1 ? items[0] : nil,
                            items: images)
                    }

                    if !videos.isEmpty || model.videoActionOptions.mode != .convert {
                        VideoActionSection(
                            options: $model.videoActionOptions, items: items, isPhotos: false,
                            usesCopyDestination: model.effectiveFileDestination != .replace)
                    }

                    if !videos.isEmpty {
                        if model.videoActionOptions.mode == .convert {
                            ConvertInspector(
                                sources: videos.map(model.inspectorSource(for:)), preset: $model.selectionPreset,
                                advanced: $model.advanced,
                                saveLocation: $model.saveLocation)
                        } else {
                            Section {
                                SaveDestinationPicker(location: $model.saveLocation)
                            } header: {
                                Label("Save To", systemImage: "folder")
                            }
                        }
                    } else {
                        Section {
                            SaveDestinationPicker(location: $model.saveLocation)
                        } header: {
                            Label("Save To", systemImage: "folder")
                        }
                    }

                    // Add to Queue is in the toolbar; what it would skip is said here.
                    if !model.queueableItems.isEmpty, model.queueableItems.count < model.selectedItems.count {
                        Section {
                        } footer: {
                            Label("Missing files are skipped.", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .formStyle(.grouped)
                .animation(
                    Motion.animation(.smooth(duration: 0.2), reduceMotion: reduceMotion),
                    value: items.map(\.id))
                .onChange(of: model.selectionPreset) { _, _ in
                    StudioHaptics.selection()
                }
                .onChange(of: model.videoActionOptions.mode) { _, _ in
                    StudioHaptics.selection()
                }
            }
        }
    }

    /// Liquid Glass summary card when multiple items are selected in the local library.
    private struct MultiSelectionSummaryCard: View {
        let totalCount: Int
        let videoCount: Int
        let imageCount: Int
        let totalBytes: Int64
        let prediction: LibraryInsight.Prediction?
        let presetName: String?

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var breakdownText: String {
            var parts: [String] = []
            if videoCount > 0 { parts.append(videoCount == 1 ? "1 video" : "\(videoCount.formatted()) videos") }
            if imageCount > 0 { parts.append(imageCount == 1 ? "1 image" : "\(imageCount.formatted()) images") }
            return parts.joined(separator: " · ")
        }

        private var savingsPillText: String? {
            guard let prediction, prediction.saved > 0 else { return nil }
            let pct = ByteFormat.savedPercent(before: prediction.before, after: prediction.after) ?? ""
            return "\(pct) · Save \(ByteFormat.string(prediction.saved))"
        }

        var body: some View {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 30, height: 30)
                        .background(
                            Color.blue.opacity(reduceTransparency ? 0.24 : 0.14),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.blue.opacity(0.28), lineWidth: 1)
                        }
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(totalCount.formatted()) Items Selected")
                            .font(.headline)
                            .monospacedDigit()
                        Text(breakdownText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 4)
                }

                WrappingRow(spacing: 6) {
                    summaryPill(
                        ByteFormat.string(totalBytes),
                        systemImage: "internaldrive",
                        tint: .secondary
                    )
                    if let savingsPillText {
                        summaryPill(
                            savingsPillText,
                            systemImage: "arrow.down.right.circle.fill",
                            tint: .green
                        )
                        .help(
                            presetName.map { "Projected savings at the \($0) preset" }
                                ?? "Projected savings with current settings"
                        )
                    }
                }
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: (prediction?.saved ?? 0) > 0 ? .green : nil
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                [
                    "\(totalCount) items selected",
                    breakdownText,
                    ByteFormat.string(totalBytes),
                    savingsPillText,
                ]
                .compactMap { $0 }
                .joined(separator: ", "))
        }

        private func summaryPill(_ text: String, systemImage: String, tint: Color) -> some View {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                Text(text)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(tint == .secondary ? Color.primary : tint)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (tint == .secondary ? Color.primary : tint).opacity(reduceTransparency ? 0.16 : 0.10),
                in: Capsule()
            )
        }
    }

    /// Liquid Glass header summary card for one selected item: poster, filename, resolution, codec/format, file size,
    /// projected savings pill, metadata chips, and availability status.
    struct ItemSummaryHeader: View {
        let item: VideoItem
        let thumbnails: ThumbnailSource
        var prediction: LibraryInsight.Prediction? = nil
        var presetName: String? = nil

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var image: CGImage?

        private var savingsBadgeText: String? {
            guard let prediction, prediction.saved > 0 else { return nil }
            return ByteFormat.savedPercent(before: prediction.before, after: prediction.after)
        }

        private var savingsPillText: String? {
            guard let prediction, prediction.saved > 0 else { return nil }
            if let pct = savingsBadgeText {
                return "\(pct) · Save \(ByteFormat.string(prediction.saved))"
            }
            return "Save \(ByteFormat.string(prediction.saved))"
        }

        private var sizeText: String {
            item.isSizePending ? "Pending…" : ByteFormat.string(item.byteSize)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                poster

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(item.fileURL?.path ?? item.name)

                    let detailLine = ItemDescription.details(item)
                    if !detailLine.isEmpty {
                        Text(detailLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                specPills

                let chips = LibraryInsight.chips(for: item)
                if !chips.isEmpty { ChipRow(chips: chips) }

                if !item.isAvailable {
                    StatusLabel(
                        "The file is missing or its drive isn't connected.",
                        systemImage: "exclamationmark.circle",
                        tint: .orange)
                }
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: (prediction?.saved ?? 0) > 0 ? .green : nil
            )
            // Keyed on the whole item: a re-read in place (same path, new file) or a move loads the new poster.
            .task(id: item) {
                image = nil
                guard item.isAvailable else { return }
                let loaded = await thumbnails.image(for: item, maxPixel: 640)
                guard !Task.isCancelled else { return }
                if reduceMotion {
                    image = loaded
                } else {
                    withAnimation(.easeOut(duration: 0.18)) {
                        image = loaded
                    }
                }
            }
        }

        private var specPills: some View {
            WrappingRow(spacing: 6) {
                if let resolution = ItemDescription.resolution(item) {
                    specPill(resolution, systemImage: "viewfinder", tint: .blue)
                        .help("Current pixel resolution: \(resolution)")
                }
                if let format = ItemDescription.formatLabel(item) {
                    specPill(format, systemImage: item.isImage ? "photo" : "film", tint: .indigo)
                        .help(item.isImage ? "Current image format: \(format)" : "Current video codec: \(format)")
                }
                specPill(sizeText, systemImage: "internaldrive", tint: .secondary)
                    .help("Current file size: \(sizeText)")

                if let savingsPillText {
                    specPill(savingsPillText, systemImage: "arrow.down.right.circle.fill", tint: .green)
                        .help(
                            presetName.map { "Projected savings at the \($0) preset" }
                                ?? "Projected savings with current settings"
                        )
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                [
                    ItemDescription.resolution(item).map { "Resolution \($0)" },
                    ItemDescription.formatLabel(item).map { "Format \($0)" },
                    "File size \(sizeText)",
                    savingsPillText.map { "Projected savings \($0)" },
                ]
                .compactMap { $0 }
                .joined(separator: ", "))
        }

        private func specPill(_ text: String, systemImage: String, tint: Color) -> some View {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                Text(text)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(tint == .secondary ? Color.primary : tint)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (tint == .secondary ? Color.primary : tint).opacity(reduceTransparency ? 0.16 : 0.10),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    (tint == .secondary ? Color.primary : tint).opacity(0.18),
                    lineWidth: 0.75
                )
            }
        }

        private var poster: some View {
            let posterCorner: CGFloat = density == .compact ? 8 : 10
            let shape = RoundedRectangle(cornerRadius: posterCorner, style: .continuous)
            return Rectangle()
                .fill(.quaternary)
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: item.isImage ? "photo" : "film")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let savingsBadgeText {
                        Text(savingsBadgeText)
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.green.gradient, in: Capsule())
                            .padding(8)
                    }
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        Color.primary.opacity(reduceTransparency ? 0.22 : AppDesignTokens.hairlineOpacity),
                        lineWidth: 0.75
                    )
                }
                .accessibilityHidden(true)
        }
    }
#endif
