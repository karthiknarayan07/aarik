import Foundation
import Observation
import SwiftUI

/// Value describing a transient floating toast notification in the studio chrome.
public struct StudioToastItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let systemImage: String
    public let tint: Color
    public let actionLabel: String?

    public init(
        id: UUID = UUID(),
        title: String,
        systemImage: String = "checkmark.circle.fill",
        tint: Color = .green,
        actionLabel: String? = nil
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.actionLabel = actionLabel
    }
}

/// Observable coordinator that presents one transient studio toast at a time with cancellable auto-dismiss.
@MainActor
@Observable
public final class StudioToastCenter {
    public private(set) var currentToast: StudioToastItem?

    @ObservationIgnored private var pendingAction: (@MainActor () -> Void)?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    public init() {}

    /// Presents a toast pill and replaces any active toast, cancelling its pending dismiss timer.
    public func show(
        _ title: String,
        systemImage: String = "checkmark.circle.fill",
        tint: Color = .green,
        duration: Duration = .seconds(1.8),
        actionLabel: String? = nil,
        onAction: (@MainActor () -> Void)? = nil
    ) {
        dismissTask?.cancel()
        dismissTask = nil

        let item = StudioToastItem(
            title: title,
            systemImage: systemImage,
            tint: tint,
            actionLabel: actionLabel
        )
        currentToast = item
        pendingAction = onAction

        let toastID = item.id
        let delay = duration > .zero ? duration : .zero
        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.currentToast?.id == toastID else {
                return
            }
            self.currentToast = nil
            self.pendingAction = nil
            self.dismissTask = nil
        }
    }

    /// Dismisses the active toast and invokes its attached action callback, if any.
    public func triggerAction() {
        let action = pendingAction
        dismiss()
        action?()
    }

    /// Immediately hides the active toast and cancels its auto-dismiss timer.
    public func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        pendingAction = nil
        currentToast = nil
    }
}

extension EnvironmentValues {
    @Entry public var studioToast: StudioToastCenter? = nil
}

/// Top-center floating Liquid Glass capsule overlay rendering the active toast from `StudioToastCenter`.
public struct StudioToastOverlay: View {
    public let center: StudioToastCenter

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(center: StudioToastCenter) {
        self.center = center
    }

    private var toastTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.94))
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let toast = center.currentToast {
                toastPill(toast)
                    .id(toast.id)
                    .transition(toastTransition)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 12)
        .padding(.horizontal, 16)
        .animation(
            reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82),
            value: center.currentToast?.id
        )
    }

    @ViewBuilder
    private func toastPill(_ toast: StudioToastItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(toast.tint)
                .accessibilityHidden(true)

            Text(toast.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)

            if let actionLabel = toast.actionLabel, !actionLabel.isEmpty {
                Button {
                    StudioHaptics.selection()
                    center.triggerAction()
                } label: {
                    Text(actionLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(toast.tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(toast.tint.opacity(reduceTransparency ? 0.22 : 0.14), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(toast.tint.opacity(0.32), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .contentShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .studioGlassSurface(cornerRadius: 999, tint: toast.tint)
        .shadow(color: .black.opacity(reduceTransparency ? 0.08 : 0.14), radius: 12, y: 4)
        .allowsHitTesting(toast.actionLabel != nil)
        .accessibilityElement(children: .combine)
    }
}
