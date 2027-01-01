#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import SwiftUI

    /// The Liquid Glass bar over a grid while selecting: "3 Videos · Save 1.2 GB" and a Next button to review
    /// resolution, quality, and save options before queuing.
    struct IOSSelectionBar: View {
        let model: ConvertModel
        let count: Int
        @Binding var isSelecting: Bool
        let clear: () -> Void

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var isShowingOptions = false

        var body: some View {
            Group {
                if isSelecting && count > 0 {
                    VStack(spacing: density == .compact ? 6 : 8) {
                        Text(
                            QueueButtonTitle.selectionSummary(
                                count: count,
                                saved: model.couldFreeSelected > 0 ? ByteFormat.string(model.couldFreeSelected) : nil)
                        )
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("selectionSummary")
                        Button {
                            StudioHaptics.lightImpact()
                            isShowingOptions = true
                        } label: {
                            Label("Next", systemImage: "chevron.right")
                                .labelStyle(.titleAndIcon)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .disabled(!model.canAddSelectionToQueue || model.isPreparingToQueue)
                        .accessibilityIdentifier("selectionNext")
                    }
                    .padding(density.cardPadding)
                    .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .blue)
                    .shadow(color: .black.opacity(reduceTransparency ? 0.05 : 0.12), radius: 12, y: 4)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: model.isSelecting) { _, active in
                if !active && isSelecting {
                    clear()
                    isSelecting = false
                }
            }
            .sheet(isPresented: $isShowingOptions) {
                IOSLibraryInspector(
                    model: model, isCompact: true,
                    onQueued: {
                        clear()
                        isSelecting = false
                    },
                    dismiss: { isShowingOptions = false })
            }
        }
    }
#endif
