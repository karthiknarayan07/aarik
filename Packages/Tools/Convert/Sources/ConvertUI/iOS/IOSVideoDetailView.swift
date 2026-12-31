#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import SwiftUI

    /// What a tap on a grid tile opens: the item's own page, reached with a zoom from its tile. Shows details,
    /// 1-tap preset and target pills, interactive before/after comparison, and a thumb-reachable Liquid Glass bar.
    struct IOSVideoDetailView: View {
        @Bindable var model: ConvertModel
        let id: UUID

        @Environment(\.studioDensity) private var density
        @Environment(\.studioToast) private var toast
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var item: VideoItem? {
            model.photos.items.first { $0.id == id } ?? model.library.items.first { $0.id == id }
        }

        private var name: String {
            item?.name ?? "Item"
        }

        private var activeActionSummary: String {
            if item?.isImage == true {
                if model.imageAdvanced.targetSize != .off {
                    return "\(model.imageAdvanced.resolution.title) · \(model.imageAdvanced.targetSize.title)"
                }
                return "\(model.imageAdvanced.resolution.title) · \(Int(model.imageAdvanced.qualityPercent.rounded()))%"
            }
            if model.advanced.shareTarget != .none {
                return "\(model.advanced.resolution.title) · \(model.advanced.shareTarget.title)"
            }
            return "\(model.preset.displayName) · \(model.advanced.resolution.title)"
        }

        var body: some View {
            IOSLibraryInspector(model: model, isCompact: false, itemID: id, dismiss: {})
                .navigationTitle(name)
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    quickActionDock
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            StudioHaptics.lightImpact()
                            model.requestAddSelectionToQueue(startsQueue: false)
                            if model.lossReview == nil && !model.isConfirmingReplace {
                                toast?.show("Added to Queue", systemImage: "plus.circle.fill", tint: .blue)
                            }
                        } label: {
                            Label(model.toolbarAddToQueueTitle, systemImage: "plus")
                        }
                        .disabled(!model.canAddSelectionToQueue)
                        .accessibilityIdentifier("detail.addToQueue")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Convert Now") {
                            StudioHaptics.lightImpact()
                            model.convertSelectionNow()
                            if model.lossReview == nil && !model.isConfirmingReplace {
                                toast?.show("Conversion Started", systemImage: "bolt.circle.fill", tint: .green)
                            }
                        }
                        .disabled(!model.canAddSelectionToQueue)
                        .accessibilityIdentifier("detail.convertNow")
                    }
                }
                .sensoryFeedback(.success, trigger: model.activity.queue)
                .accessibilityIdentifier("videoDetail")
        }

        private var quickActionDock: some View {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeActionSummary)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(model.isPhotosPage ? "Saves to Photos" : "Saves copy to Files")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button {
                    StudioHaptics.lightImpact()
                    model.requestAddSelectionToQueue(startsQueue: false)
                    if model.lossReview == nil && !model.isConfirmingReplace {
                        toast?.show("Added to Queue", systemImage: "plus.circle.fill", tint: .blue)
                    }
                } label: {
                    Label("Queue", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!model.canAddSelectionToQueue)

                Button {
                    StudioHaptics.lightImpact()
                    model.convertSelectionNow()
                    if model.lossReview == nil && !model.isConfirmingReplace {
                        toast?.show("Conversion Started", systemImage: "bolt.circle.fill", tint: .green)
                    }
                } label: {
                    Label("Start", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!model.canAddSelectionToQueue)
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 3)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .shadow(color: .black.opacity(reduceTransparency ? 0.05 : 0.1), radius: 10, y: 3)
            .padding(.horizontal)
            .padding(.bottom, 4)
        }
    }
#endif
