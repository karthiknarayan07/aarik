#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import SwiftUI

    /// Native iOS sheet naming what each video would lose and letting the user skip any before queueing.
    struct IOSLossConfirmationSheet: View {
        @Binding var review: LossReview
        let cancel: () -> Void
        let convert: () -> Void
        @Environment(\.studioDensity) private var density

        private var title: String {
            if review.settings.videoAction != nil { return "Review Changes to the Copy" }
            return review.entries.count == 1
                ? "1 Video Will Lose Metadata" : "\(review.entries.count) Videos Will Lose Metadata"
        }

        var body: some View {
            NavigationStack {
                List {
                    Section {
                        ForEach($review.entries) { $entry in
                            let lostText = "Loses \(entry.lost.joined(separator: ", "))"
                            Toggle(isOn: $entry.skip) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    StatusLabel(lostText, systemImage: "exclamationmark.triangle", tint: .orange)
                                        .font(.caption)
                                }
                            }
                            .padding(.vertical, density == .compact ? 0 : 2)
                            .accessibilityLabel("Skip \(entry.name). \(lostText)")
                        }
                    } header: {
                        Text(
                            review.settings.videoAction == nil
                                ? "Converting can't keep everything in these videos. "
                                    + "Turn on Skip for any you'd rather leave as they are."
                                : "The original stays unchanged. These items won't be included in the copy."
                        )
                        .textCase(nil)
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) {
                            StudioHaptics.selection()
                            cancel()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Convert Anyway") {
                            StudioHaptics.lightImpact()
                            convert()
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            }
        }
    }
#endif
