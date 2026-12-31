#if os(macOS)
    import AppCore
    import AppUI
    import Convert
    import LocalLibrary
    import MediaEngine
    import SwiftUI
    import UniformTypeIdentifiers

    /// macOS Inspector section set for image selections: studio glass output summary, resolution presets with live
    /// resulting dimensions & byte estimates, output format, quality slider, lossless mode, custom dimensions, target
    /// size cap, Live Photo option, and metadata outcome preview.
    struct ImageInspectorSection: View {
        @Binding var options: ImageAdvancedOptions
        var singleItem: VideoItem? = nil
        var items: [VideoItem] = []

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var showsMoreOptions = false
        @State private var showsCompareSheet = false

        private var compareSourceURL: URL? {
            guard let item = singleItem, item.isImage, item.isAvailable else { return nil }
            return item.fileURL
        }

        private var sourceUTI: String {
            singleItem?.imageSourceUTI ?? items.first?.imageSourceUTI ?? UTType.heic.identifier
        }

        private var sourceFormat: ImageOutputFormat {
            ImageOutputFormat.keepOriginal.resolvedFormat(sourceUTI: sourceUTI)
        }

        private var effectiveFormat: ImageOutputFormat {
            options.format.resolvedFormat(sourceUTI: sourceUTI)
        }

        private var decision: ImagePlanDecision? {
            guard let item = singleItem else { return nil }
            return ImagePlanner.decide(
                byteSize: item.byteSize,
                pixelSize: item.pixelSize,
                sourceUTI: item.imageSourceUTI,
                inventory: item.inventory,
                spec: options.spec,
                isLivePhoto: item.badges.contains(.livePhoto)
            )
        }

        private var resolutionEstimates: [ImageResolutionEstimate]? {
            guard let item = singleItem, item.pixelSize.width > 0, item.pixelSize.height > 0 else { return nil }
            return ImageLossCheck.resolutionEstimates(
                sourcePixelSize: item.pixelSize,
                sourceBytes: item.byteSize,
                sourceUTI: item.imageSourceUTI,
                baseSpec: options.spec,
                isLivePhoto: item.badges.contains(.livePhoto)
            )
        }

        private var customEnabled: Binding<Bool> {
            Binding {
                options.resolution == .custom
            } set: { enabled in
                StudioHaptics.selection()
                withAnimation(Motion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) {
                    options.resolution = enabled ? .custom : .keepOriginal
                }
            }
        }

        private var summaryMetrics: (currentBytes: Int64, estimatedBytes: Int64?, resolutionText: String?)? {
            if let item = singleItem {
                let res = ItemDescription.resolution(item)
                let est: Int64? =
                    if case .convert(_, _, _, let bytes, _) = decision {
                        bytes
                    } else {
                        nil
                    }
                return (item.byteSize, est, res)
            }
            guard !items.isEmpty else { return nil }
            let totalBytes = items.reduce(Int64(0)) { $0 + $1.byteSize }
            let prediction = LibraryInsight.prediction(
                for: items, preset: { _ in .balanced }, imageSpec: options.spec)
            let est = prediction.map(\.after)
            let countLabel = items.count == 1 ? "1 image" : "\(items.count.formatted()) images"
            return (totalBytes, est, countLabel)
        }

        var body: some View {
            if let metrics = summaryMetrics {
                Section {
                    imageSummaryCard(
                        currentBytes: metrics.currentBytes,
                        estimatedBytes: metrics.estimatedBytes,
                        resolutionText: metrics.resolutionText
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                QuickImageFormatBar(options: $options, sourceUTI: sourceUTI)
                if let compareSourceURL {
                    Button {
                        StudioHaptics.selection()
                        showsCompareSheet = true
                    } label: {
                        Label("Compare Before & After…", systemImage: "rectangle.split.2x1")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .help("Preview image quality and estimated size side by side before converting")
                    .accessibilityLabel("Compare before and after")
                    .accessibilityHint("Opens a side-by-side preview of the converted image")
                    .accessibilityIdentifier("imageInspector.compareBeforeAfter")
                    .sheet(isPresented: $showsCompareSheet) {
                        ImageBeforeAfterCompareView(
                            sourceURL: compareSourceURL,
                            sourceUTI: sourceUTI,
                            options: $options,
                            onDismiss: { showsCompareSheet = false }
                        )
                    }
                }
            } header: {
                Label("Format & Quality", systemImage: "slider.horizontal.3")
            }

            Section {
                VStack(spacing: density == .compact ? 4 : 6) {
                    ForEach(ImageAdvancedOptions.Resolution.primaryCases) { option in
                        resolutionRow(option)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Label("Image Resolution", systemImage: "arrow.up.left.and.arrow.down.right")
            }

            Section {
                DisclosureGroup("More Options", isExpanded: $showsMoreOptions) {
                    if effectiveFormat.supportsLossless {
                        Toggle("Lossless Compression", isOn: $options.isLossless)
                            .help(
                                "Encode without lossy compression artifacts when supported by "
                                    + "\(effectiveFormat.title)"
                            )
                            .onChange(of: options.isLossless) { _, _ in
                                StudioHaptics.selection()
                            }
                    }

                    Toggle("Custom Max Dimensions", isOn: customEnabled)
                        .help("Constrain the converted image to a custom maximum width and height in pixels")

                    if options.resolution == .custom {
                        HStack(spacing: 6) {
                            Text("Max W × H")
                            Spacer()
                            TextField("Width", value: $options.customMaxWidth, format: .number)
                                .frame(width: 70)
                                .monospacedDigit()
                                .accessibilityLabel("Maximum width in pixels")
                            Text("×").foregroundStyle(.secondary)
                            TextField("Height", value: $options.customMaxHeight, format: .number)
                                .frame(width: 70)
                                .monospacedDigit()
                                .accessibilityLabel("Maximum height in pixels")
                            Text("px").foregroundStyle(.secondary)
                        }
                        .help("Maximum pixel bounds while preserving aspect ratio")
                    }

                    Picker("Target File Size", selection: $options.targetSize) {
                        ForEach(ImageAdvancedOptions.TargetSize.allCases) { target in
                            Text(target.title).tag(target)
                        }
                    }
                    .help("Optionally cap the output file size by adjusting compression quality")
                    .onChange(of: options.targetSize) { _, _ in
                        StudioHaptics.selection()
                    }

                    if options.targetSize == .custom {
                        HStack(spacing: 6) {
                            Text("Max Size (KB)")
                            Spacer()
                            TextField("KB", value: $options.customTargetKB, format: .number)
                                .frame(width: 80)
                                .monospacedDigit()
                                .accessibilityLabel("Maximum file size in kilobytes")
                        }
                        .help("Target maximum file size in kilobytes")
                    }

                    if items.contains(where: { $0.badges.contains(.livePhoto) }) {
                        Picker("Live Photos", selection: $options.livePhotoMode) {
                            ForEach(LivePhotoMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .help("Choose whether to preserve Live Photo motion or convert to a still photo")
                        .onChange(of: options.livePhotoMode) { _, _ in
                            StudioHaptics.selection()
                        }
                    }
                }
            }

            if let decision {
                Section {
                    switch decision {
                    case .convert(_, _, _, _, let predicted):
                        MetadataSummary(report: predicted)
                    case .keptAsIs(let reason, _):
                        Label("Kept as is: \(reason)", systemImage: "equal.circle")
                            .foregroundStyle(.secondary)
                            .accessibilityElement(children: .combine)
                    }
                } header: {
                    Label("What Happens to Metadata", systemImage: "info.circle")
                }
            }
        }

        private func imageSummaryCard(
            currentBytes: Int64,
            estimatedBytes: Int64?,
            resolutionText: String?
        ) -> some View {
            let savedBytes = estimatedBytes.map { max(Int64(0), currentBytes - $0) } ?? 0
            let savedPercent =
                estimatedBytes.flatMap { after -> String? in
                    guard after < currentBytes else { return nil }
                    return ByteFormat.savedPercent(before: currentBytes, after: after)
                }
            let formatFlow =
                sourceFormat == effectiveFormat
                ? effectiveFormat.title
                : "\(sourceFormat.title) → \(effectiveFormat.title)"

            return VStack(alignment: .leading, spacing: density == .compact ? 6 : 8) {
                HStack(spacing: 8) {
                    Image(systemName: "photo.badge.checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 24, height: 24)
                        .background(
                            Color.blue.opacity(reduceTransparency ? 0.24 : 0.14),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    Text("Image Output")
                        .font(.subheadline.weight(.semibold))

                    Spacer(minLength: 4)

                    if let savedPercent, savedBytes > 0 {
                        Text("\(savedPercent) · Save \(ByteFormat.string(savedBytes))")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Color.green.opacity(reduceTransparency ? 0.22 : 0.14),
                                in: Capsule()
                            )
                            .help("Estimated savings with current image format, quality, and resolution settings")
                    }
                }

                WrappingRow(spacing: 6) {
                    if let resolutionText {
                        metaPill(resolutionText, systemImage: "viewfinder", tint: .blue)
                    }
                    metaPill(formatFlow, systemImage: "doc", tint: .indigo)
                    if currentBytes > 0 {
                        let sizeFlow =
                            if let estimatedBytes, estimatedBytes < currentBytes {
                                "\(ByteFormat.string(currentBytes)) → ~\(ByteFormat.string(estimatedBytes))"
                            } else {
                                ByteFormat.string(currentBytes)
                            }
                        metaPill(sizeFlow, systemImage: "internaldrive", tint: .secondary)
                    }
                }
            }
            .padding(density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: density.cardCornerRadius,
                tint: savedBytes > 0 ? .green : .blue
            )
            .animation(
                Motion.animation(.smooth(duration: 0.2), reduceMotion: reduceMotion),
                value: estimatedBytes)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                [
                    "Image output summary",
                    resolutionText,
                    formatFlow,
                    currentBytes > 0 ? "Current size \(ByteFormat.string(currentBytes))" : nil,
                    savedPercent.map { "Projected savings \($0)" },
                ]
                .compactMap { $0 }
                .joined(separator: ", "))
        }

        private func metaPill(_ text: String, systemImage: String, tint: Color) -> some View {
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

        private func resolutionRow(_ option: ImageAdvancedOptions.Resolution) -> some View {
            let isSelected = options.resolution == option
            let est = resolutionEstimates?.first { $0.option == option }
            let detailText: String =
                if let est {
                    "\(Int(est.outputPixelSize.width.rounded())) × "
                        + "\(Int(est.outputPixelSize.height.rounded())) · ~\(ByteFormat.string(est.estimatedBytes))"
                } else {
                    option.summary
                }
            let pctText: String? =
                est.flatMap { estimate in
                    guard estimate.estimatedBytes < estimate.sourceBytes else { return nil }
                    return ByteFormat.savedPercent(before: estimate.sourceBytes, after: estimate.estimatedBytes)
                }

            return Button {
                StudioHaptics.selection()
                withAnimation(Motion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion)) {
                    options.resolution = option
                }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                        Text(detailText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 6)
                    if let pctText {
                        Text(pctText)
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Color.green.opacity(reduceTransparency ? 0.22 : 0.12),
                                in: Capsule()
                            )
                    }
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, density.rowVerticalPadding)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.accentColor.opacity(reduceTransparency ? 0.20 : 0.12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.36), lineWidth: 1)
                            }
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Resize output to \(option.title): \(detailText)")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                [option.title, detailText, pctText.map { "saves \($0.dropFirst())" }]
                    .compactMap { $0 }
                    .joined(separator: ", "))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
#endif
