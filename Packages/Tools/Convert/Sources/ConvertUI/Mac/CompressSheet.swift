#if os(macOS)
    import AppCore
    import AppUI
    import Convert
    import LocalLibrary
    import SwiftUI

    /// Native compression preset sheet for the selected Local Files or Photos videos.
    struct CompressSheet: View {
        @Bindable var model: ConvertModel

        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var studioToast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var localItems: [VideoItem] { model.isPhotosPage ? [] : model.queueableItems }
        private var photoItems: [VideoItem] { model.isPhotosPage ? model.selectedPhotoItems : [] }
        private var itemCount: Int { model.isPhotosPage ? photoItems.count : localItems.count }

        private var title: String {
            itemCount == 1 ? "Compress Video" : "Compress \(itemCount) Videos"
        }

        private var totalBytes: Int64 {
            let items = model.isPhotosPage ? photoItems : localItems
            return items.reduce(0) { $0 + $1.byteSize }
        }

        private var destinationText: String {
            if model.isPhotosPage {
                switch model.photosSaveLocation.choice {
                case .newAsset: return "Photos, as a new video"
                case .replace: return "Replace Original in Photos"
                case .folder: return model.photosSaveLocation.folder?.lastPathComponent ?? "Folder"
                }
            }
            switch model.saveLocation.choice {
            case .nextToOriginal: return "Next to Original"
            case .documents: return AppInfo.displayName
            case .replace: return "Replace Original"
            case .folder: return model.saveLocation.folder?.lastPathComponent ?? "Folder"
            }
        }

        private var selectedDetail: String {
            if !model.isPhotosPage, localItems.count == 1 {
                let item = localItems[0]
                let estimates = SavingsCalculator.compressEstimates(
                    byteSize: item.byteSize, inventory: item.inventory
                )
                if let match = estimates.first(where: { $0.preset == model.compressPreset }),
                    case .keptAsIs(let reason, _) = match.decision
                {
                    return "\(model.compressPreset.detail) Currently: \(reason.lowercased())."
                }
            }
            return model.compressPreset.detail
        }

        var body: some View {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                headerSection
                presetCardsSection
                destinationSection
                actionFooter
            }
            .padding(density.cardPadding + 4)
            .frame(minWidth: 460)
            .presentationSizing(.form)
        }

        private var headerSection: some View {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.indigo.opacity(0.24), Color.indigo.opacity(0.1)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "rectangle.compress.vertical")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.indigo)
                }
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                    Text("Keeps resolution, frame rate, HDR, and all metadata.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if totalBytes > 0 {
                    Text(ByteFormat.string(totalBytes))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .studioGlassSurface(cornerRadius: 999)
                        .accessibilityLabel("Original size \(ByteFormat.string(totalBytes))")
                }
            }
        }

        private var presetCardsSection: some View {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                Text("Quality")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .padding(.horizontal, 2)

                VStack(spacing: density == .compact ? 8 : 10) {
                    ForEach(CompressPreset.allCases) { preset in
                        presetCard(for: preset)
                    }
                }

                Text(selectedDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }

        private func presetCard(for preset: CompressPreset) -> some View {
            let isSelected = model.compressPreset == preset
            let estimate = estimateInfo(for: preset)
            let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)

            return Button {
                StudioHaptics.selection()
                if reduceMotion {
                    model.compressPreset = preset
                } else {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        model.compressPreset = preset
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.6))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(preset.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 8)

                    Text(estimate.text)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(estimate.hasSavings ? Color.green : Color.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            (estimate.hasSavings ? Color.green : Color.secondary)
                                .opacity(reduceTransparency ? 0.2 : 0.13),
                            in: Capsule()
                        )
                }
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density.rowVerticalPadding + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioGlassSurface(
                    cornerRadius: density.cardCornerRadius,
                    tint: isSelected ? .accentColor : nil,
                    interactive: true
                )
                .overlay {
                    if isSelected {
                        shape.strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5)
                    }
                }
            }
            .buttonStyle(.plain)
            .contentShape(shape)
            .help(preset.detail)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(preset.displayName), \(estimate.text). \(preset.detail)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        private var destinationSection: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Save To", systemImage: "folder")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(destinationText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, density.cardPadding)
                .padding(.vertical, density.rowVerticalPadding + 3)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius)
                .accessibilityElement(children: .combine)

                if model.isPhotosPage {
                    Text("Details and exact savings are checked when each video is converted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)
                }
            }
        }

        private var actionFooter: some View {
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    model.isCompressPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Compress") {
                    StudioHaptics.lightImpact()
                    let count = itemCount
                    model.confirmCompress()
                    if !model.isConfirmingReplace, model.lossReview == nil, model.alert == nil {
                        studioToast?.show(
                            count == 1 ? "Added 1 video to queue" : "Added \(count) videos to queue",
                            systemImage: "rectangle.compress.vertical",
                            tint: .indigo
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canAddSelectionToQueue)
                .help("Add the selected videos to the queue to compress")
            }
        }

        private func estimateInfo(for preset: CompressPreset) -> (text: String, hasSavings: Bool) {
            if model.isPhotosPage {
                return (preset.approximateSavingText, true)
            }
            if localItems.count == 1 {
                let item = localItems[0]
                let estimate = SavingsCalculator.compressEstimates(byteSize: item.byteSize, inventory: item.inventory)
                    .first { $0.preset == preset }
                guard let bytes = estimate?.estimatedBytes else { return ("Kept as is", false) }
                let size = "≈ \(ByteFormat.string(bytes))"
                guard let saved = ByteFormat.savedPercent(before: item.byteSize, after: bytes) else {
                    return (size, bytes < item.byteSize)
                }
                return ("\(size) (\(saved))", bytes < item.byteSize)
            }
            let freed = SavingsCalculator.couldFreeBytes(
                for: localItems.map(\.savingsSource), compressPreset: preset
            )
            return freed > 0
                ? ("Could free about \(ByteFormat.string(freed))", true)
                : ("Already small", false)
        }
    }
#endif
