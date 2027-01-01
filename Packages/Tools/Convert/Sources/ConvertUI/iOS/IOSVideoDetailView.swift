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

        @Environment(\.openToolRoute) private var openRoute
        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var item: VideoItem? {
            model.photos.items.first { $0.id == id } ?? model.library.items.first { $0.id == id }
        }

        private var itemJobStatus: LibraryItemJobStatus? {
            item.flatMap { model.jobStatus(for: $0) }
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
                    VStack(spacing: 8) {
                        if itemJobStatus?.isActive != true,
                            model.isPreparingToQueue || !model.queuedJobs.isEmpty
                        {
                            IOSActiveQueueBanner(model: model)
                        }
                        quickActionDock
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            StudioHaptics.lightImpact()
                            model.requestAddSelectionToQueue(startsQueue: false)
                        } label: {
                            if model.isPreparingToQueue {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label(model.toolbarAddToQueueTitle, systemImage: "plus")
                            }
                        }
                        .disabled(!model.canAddSelectionToQueue || model.isPreparingToQueue)
                        .accessibilityIdentifier("detail.addToQueue")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Convert Now") {
                            StudioHaptics.lightImpact()
                            model.convertSelectionNow()
                        }
                        .disabled(!model.canAddSelectionToQueue || model.isPreparingToQueue)
                        .accessibilityIdentifier("detail.convertNow")
                    }
                }
                .sensoryFeedback(.success, trigger: model.activity.queue)
                .accessibilityIdentifier("videoDetail")
        }

        private var quickActionDock: some View {
            VStack(spacing: 8) {
                if let status = itemJobStatus {
                    itemStatusRow(status)
                    Divider()
                }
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
                    } label: {
                        if model.isPreparingToQueue {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("Queue", systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(!model.canAddSelectionToQueue || model.isPreparingToQueue)

                    Button {
                        StudioHaptics.lightImpact()
                        model.convertSelectionNow()
                    } label: {
                        if model.isPreparingToQueue {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Preparing…")
                                    .font(.subheadline.weight(.semibold))
                            }
                        } else {
                            Label("Start", systemImage: "bolt.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(!model.canAddSelectionToQueue || model.isPreparingToQueue)
                }
            }
            .padding(.horizontal, density.cardPadding)
            .padding(.vertical, density.rowVerticalPadding + 3)
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .shadow(color: .black.opacity(reduceTransparency ? 0.05 : 0.1), radius: 10, y: 3)
            .padding(.horizontal)
            .padding(.bottom, 4)
        }

        private func itemStatusRow(_ status: LibraryItemJobStatus) -> some View {
            HStack(spacing: 8) {
                IOSItemJobStatusBadge(status: status, compact: false)
                if case .failed(let reason) = status {
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 6)
                if status.isActive {
                    Button {
                        StudioHaptics.selection()
                        openRoute(model.route(to: .queue))
                    } label: {
                        Text("View Queue")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Color.accentColor.opacity(reduceTransparency ? 0.24 : 0.14),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .contentShape(Capsule())
                    .accessibilityIdentifier("detail.viewQueue")
                }
            }
        }
    }
#endif
