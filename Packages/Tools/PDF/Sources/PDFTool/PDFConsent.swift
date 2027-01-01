import Foundation
import Observation
import SwiftUI

/// The one-time "About PDF copies" acknowledgement. It is remembered in `UserDefaults` (never a password, never a
/// file name) and shared by every action.
@MainActor
@Observable
public final class PDFConsent {
    static let key = "pdf.copyConsentAcknowledged"

    @ObservationIgnored private let defaults: UserDefaults
    public private(set) var isAcknowledged: Bool

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isAcknowledged = defaults.bool(forKey: Self.key)
    }

    public func acknowledge() {
        isAcknowledged = true
        defaults.set(true, forKey: Self.key)
    }

    static let points: [(symbol: String, text: String)] = [
        (
            "doc.on.doc",
            "Each result is a new copy. You can save it, share it, or choose to replace an original afterward."
        ),
        ("calendar", "The creation date of a copy may be reset."),
        (
            "exclamationmark.shield",
            "PDFs with forms, signatures, comments, links, bookmarks, attachments or scripts are refused, so nothing is lost silently."
        ),
    ]
}

/// "About PDF copies": what a copy does and does not keep. Shown before the first copy, and from each screen's note.
struct PDFConsentSheet: View {
    let startsCopy: Bool
    let onContinue: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("About PDF Copies", systemImage: "info.circle.fill")
                .font(.title2.bold())
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(PDFConsent.points.enumerated()), id: \.offset) { _, point in
                    Label {
                        Text(point.text).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: point.symbol)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.tint)
                            .frame(width: 24)
                    }
                }
            }
            #if os(macOS)
                HStack(spacing: 10) {
                    Spacer()
                    if startsCopy {
                        Button("Cancel", role: .cancel, action: onCancel)
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .keyboardShortcut(.cancelAction)
                    }
                    Button("Continue", action: onContinue)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .keyboardShortcut(.defaultAction)
                }
            #else
                HStack(spacing: 12) {
                    if startsCopy {
                        Button(role: .cancel, action: onCancel) {
                            Text("Cancel")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)
                    }
                    Button(action: onContinue) {
                        Text("Continue")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                }
            #endif
        }
        .padding(24)
        #if os(macOS)
            .frame(width: 440)
        #else
            .presentationDetents([.medium])
        #endif
    }
}
