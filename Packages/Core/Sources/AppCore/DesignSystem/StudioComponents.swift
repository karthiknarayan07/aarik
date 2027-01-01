import CoreGraphics
import Foundation
import QuickLook
import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Applies a Liquid Glass surface with automatic fallbacks for Reduce Transparency and disabled glass mode.
public struct StudioGlassModifier: ViewModifier {
    public let cornerRadius: CGFloat
    public let tint: Color?
    public let interactive: Bool

    @AppStorage(LiquidGlassPreference.defaultsKey) private var liquidGlassPreference = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    public init(
        cornerRadius: CGFloat = AppDesignTokens.cardCornerRadius,
        tint: Color? = nil,
        interactive: Bool = false
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.interactive = interactive
    }

    private var usesLiquidGlass: Bool {
        liquidGlassPreference && LiquidGlassPreference.isEnabled(reduceTransparency: reduceTransparency)
    }

    private var borderColor: Color {
        if let tint {
            return tint.opacity(reduceTransparency ? 0.34 : 0.24)
        }
        let hairline = colorScheme == .dark ? AppDesignTokens.hairlineOpacity * 1.3 : AppDesignTokens.hairlineOpacity
        return Color.primary.opacity(hairline)
    }

    private static var opaqueFallbackColor: Color {
        #if os(macOS)
            Color(nsColor: .controlBackgroundColor)
        #else
            Color(uiColor: .secondarySystemBackground)
        #endif
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if usesLiquidGlass {
            glassSurface(content: content, shape: shape)
                .overlay {
                    shape.strokeBorder(borderColor, lineWidth: 1)
                }
        } else if reduceTransparency {
            content
                .background {
                    ZStack {
                        shape.fill(Self.opaqueFallbackColor)
                        if let tint {
                            shape.fill(tint.opacity(0.08))
                        }
                    }
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(borderColor, lineWidth: 1)
                }
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.regularMaterial)
                        if let tint {
                            shape.fill(tint.opacity(0.06))
                        }
                    }
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(borderColor, lineWidth: 1)
                }
        }
    }

    @ViewBuilder
    private func glassSurface(content: Content, shape: RoundedRectangle) -> some View {
        let tintedContent = content.background {
            if let tint {
                shape.fill(tint.opacity(0.07))
            }
        }
        if interactive {
            tintedContent
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius))
        } else {
            tintedContent
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        }
    }
}

extension View {
    /// Applies a unified studio glass surface respecting Liquid Glass preference and Reduce Transparency.
    @MainActor
    public func studioGlassSurface(
        cornerRadius: CGFloat = AppDesignTokens.cardCornerRadius,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(StudioGlassModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }
}

/// Airy studio drop-zone hero canvas with magnetic drag-over glow, format badges, and primary actions.
public struct StudioHeroDropCanvas: View {
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let tint: Color
    public let badges: [String]
    public let primaryButtonTitle: String
    public let secondaryButtonTitle: String?
    public let isTargeted: Bool
    public let onPrimaryAction: () -> Void
    public let onSecondaryAction: (() -> Void)?

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        badges: [String] = [],
        primaryButtonTitle: String = "Choose Files…",
        secondaryButtonTitle: String? = nil,
        isTargeted: Bool = false,
        onPrimaryAction: @escaping () -> Void,
        onSecondaryAction: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.badges = badges
        self.primaryButtonTitle = primaryButtonTitle
        self.secondaryButtonTitle = secondaryButtonTitle
        self.isTargeted = isTargeted
        self.onPrimaryAction = onPrimaryAction
        self.onSecondaryAction = onSecondaryAction
    }

    private var iconContainerSize: CGFloat {
        density == .compact ? 42 : 52
    }

    private var iconCornerRadius: CGFloat {
        density == .compact ? 11 : 14
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: density.cardCornerRadius, style: .continuous)
        VStack(spacing: density == .compact ? 10 : 14) {
            ZStack {
                RoundedRectangle(cornerRadius: iconCornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.24), tint.opacity(0.1)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: systemImage)
                    .font(.system(size: density == .compact ? 19 : 23, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: iconContainerSize, height: iconContainerSize)
            .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(title)
                    .font(density == .compact ? .headline : .title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(density == .compact ? .caption : .subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            if !badges.isEmpty {
                ViewThatFits(in: .horizontal) {
                    badgeRow
                    ScrollView(.horizontal, showsIndicators: false) {
                        badgeRow
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    StudioHaptics.lightImpact()
                    onPrimaryAction()
                } label: {
                    Text(primaryButtonTitle)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .controlSize(density == .compact ? .regular : .large)

                if let secondaryButtonTitle, let onSecondaryAction {
                    Button {
                        StudioHaptics.selection()
                        onSecondaryAction()
                    } label: {
                        Text(secondaryButtonTitle)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(density == .compact ? .regular : .large)
                }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, density.cardPadding + 8)
        .padding(.vertical, density.cardPadding + 6)
        .frame(maxWidth: .infinity, minHeight: density.heroMinHeight)
        .background {
            if isTargeted {
                RadialGradient(
                    colors: [tint.opacity(reduceTransparency ? 0.16 : 0.22), .clear],
                    center: .center,
                    startRadius: 12,
                    endRadius: 260
                )
                .clipShape(shape)
            }
        }
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: isTargeted ? tint : nil)
        .overlay {
            if isTargeted {
                shape.strokeBorder(tint, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            } else {
                shape.strokeBorder(tint.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
            }
        }
        .shadow(
            color: isTargeted && !reduceTransparency ? tint.opacity(0.26) : .clear,
            radius: 14,
            y: 4
        )
        .scaleEffect(isTargeted && !reduceMotion ? 1.01 : 1.0)
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78),
            value: isTargeted
        )
        .accessibilityElement(children: .contain)
    }

    private var badgeRow: some View {
        HStack(spacing: 6) {
            ForEach(badges, id: \.self) { badge in
                Text(badge)
                    .font(.caption2.monospaced().weight(.medium))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.12), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 1)
                    }
            }
        }
    }
}

/// Descriptor for a single sub-tool entry in `StudioSubToolStrip`.
public struct StudioSubToolItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let tint: Color

    public init(id: String, title: String, systemImage: String, tint: Color) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
    }
}

/// Sticky Liquid Glass horizontal switcher bar for navigating between suite overview and sub-tools.
public struct StudioSubToolStrip: View {
    public let suiteTitle: String
    public let items: [StudioSubToolItem]
    public let selectedID: String?
    public let onSelect: (String?) -> Void

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var selectionNamespace

    public init(
        suiteTitle: String,
        items: [StudioSubToolItem],
        selectedID: String?,
        onSelect: @escaping (String?) -> Void
    ) {
        self.suiteTitle = suiteTitle
        self.items = items
        self.selectedID = selectedID
        self.onSelect = onSelect
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if selectedID != nil {
                        Button {
                            select(nil)
                        } label: {
                            Label("All \(suiteTitle)", systemImage: "square.grid.2x2")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, density.rowVerticalPadding)
                                .background(.quaternary.opacity(0.5), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .contentShape(Capsule())

                        Divider()
                            .frame(height: 18)
                            .padding(.horizontal, 2)
                    }

                    ForEach(items) { item in
                        subToolPill(item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, density.cardPadding - 4)
                .padding(.vertical, density.rowVerticalPadding)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82),
                    value: selectedID
                )
            }
            .studioGlassSurface(cornerRadius: density.cardCornerRadius)
            .onChange(of: selectedID) { _, newValue in
                guard let newValue else { return }
                if reduceMotion {
                    proxy.scrollTo(newValue, anchor: .center)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
        }
    }

    private func select(_ id: String?) {
        StudioHaptics.selection()
        if reduceMotion {
            onSelect(id)
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                onSelect(id)
            }
        }
    }

    @ViewBuilder
    private func subToolPill(_ item: StudioSubToolItem) -> some View {
        let isSelected = selectedID == item.id
        Button {
            select(item.id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: item.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? item.tint : .secondary)
                Text(item.title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, density.rowVerticalPadding)
            .background {
                if isSelected {
                    Capsule()
                        .fill(item.tint.opacity(reduceTransparency ? 0.24 : 0.16))
                        .overlay {
                            Capsule().strokeBorder(item.tint.opacity(0.42), lineWidth: 1)
                        }
                        .matchedGeometryEffect(id: "studio.subtool.active", in: selectionNamespace)
                }
            }
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Tactile Bento card tile used across suite galleries and the home workspace.
public struct StudioBentoCard: View {
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let tint: Color
    public let badge: String?
    public let isPinned: Bool

    @Environment(\.studioDensity) private var density

    public init(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        badge: String? = nil,
        isPinned: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.badge = badge
        self.isPinned = isPinned
    }

    private var iconSize: CGFloat {
        density == .compact ? 32 : 38
    }

    private var iconCornerRadius: CGFloat {
        density == .compact ? 9 : 11
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: density == .compact ? 8 : 11) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: iconCornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint, tint.opacity(0.74)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: systemImage)
                        .font(.system(size: density == .compact ? 14 : 17, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: iconSize, height: iconSize)
                .accessibilityHidden(true)

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption2.monospaced().weight(.medium))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.14), in: Capsule())
                    }

                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .accessibilityLabel("Pinned")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(density == .compact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(density == .compact ? .caption : .subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(density.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint, interactive: true)
        .accessibilityElement(children: .combine)
    }
}

/// Adaptive studio layout pairing a primary canvas with a macOS inspector column or iOS controls sheet.
public struct StudioCanvasInspectorLayout<Canvas: View, Inspector: View>: View {
    public let inspectorTitle: String
    @Binding public var isInspectorPresented: Bool
    private let canvas: Canvas
    private let inspector: Inspector

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        inspectorTitle: String = "Inspector",
        isInspectorPresented: Binding<Bool>,
        @ViewBuilder canvas: () -> Canvas,
        @ViewBuilder inspector: () -> Inspector
    ) {
        self.inspectorTitle = inspectorTitle
        self._isInspectorPresented = isInspectorPresented
        self.canvas = canvas()
        self.inspector = inspector()
    }

    public var body: some View {
        #if os(macOS)
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .inspector(isPresented: $isInspectorPresented) {
                    inspector
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 380)
                }
        #else
            ZStack(alignment: .bottomTrailing) {
                canvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button {
                    StudioHaptics.lightImpact()
                    isInspectorPresented = true
                } label: {
                    Label("Controls", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .studioGlassSurface(cornerRadius: 22, interactive: true)
                .shadow(color: .black.opacity(reduceTransparency ? 0.08 : 0.14), radius: 10, y: 4)
                .padding(.trailing, 16)
                .padding(.bottom, 16)
                .accessibilityLabel(inspectorTitle)
            }
            .sheet(isPresented: $isInspectorPresented) {
                NavigationStack {
                    inspector
                        .navigationTitle(inspectorTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    isInspectorPresented = false
                                }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        #endif
    }
}

/// Calm centered scrollable column with density-aware spacing for form and utility tools.
public struct StudioCenteredColumn<Content: View>: View {
    public let maxWidth: CGFloat
    private let content: Content

    @Environment(\.studioDensity) private var density

    public init(maxWidth: CGFloat = 740, @ViewBuilder content: () -> Content) {
        self.maxWidth = maxWidth
        self.content = content()
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                content
            }
            .padding(density.cardPadding)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Unified floating bottom Liquid Glass result bar displaying completion status, metrics, and actions.
public struct StudioResultBar<Actions: View>: View {
    public let title: String
    public let subtitle: String?
    public let tint: Color
    public let outputURLs: [URL]
    private let actions: Actions

    @Environment(\.studioDensity) private var density
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.studioChainOutput) private var chainOutput
    @Environment(\.studioDragSession) private var dragSession
    @Environment(\.studioToast) private var toast
    #if !os(macOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var quickLookURL: URL?

    public init(
        title: String,
        subtitle: String? = nil,
        tint: Color = .green,
        outputURLs: [URL] = [],
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.outputURLs = outputURLs
        self.actions = actions()
    }

    private var usesStackedLayout: Bool {
        #if os(macOS)
            false
        #else
            horizontalSizeClass == .compact && !outputURLs.isEmpty
        #endif
    }

    public var body: some View {
        Group {
            if let firstURL = outputURLs.first {
                resultBarSurface(firstURL: firstURL)
                    .onDrag {
                        dragSession?.begin(urls: outputURLs)
                        return DragOut.itemProvider(for: firstURL)
                    } preview: {
                        dragPreviewPill(for: firstURL)
                    }
            } else {
                resultBarSurface(firstURL: nil)
            }
        }
        .quickLookPreview($quickLookURL, in: outputURLs)
    }

    @ViewBuilder
    private func resultBarSurface(firstURL: URL?) -> some View {
        Group {
            if usesStackedLayout {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        statusHeader
                        Spacer(minLength: 8)
                        if firstURL != nil {
                            dragHandle
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        actionStrip(firstURL: firstURL)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    if firstURL != nil {
                        dragHandle
                    }

                    statusHeader

                    Spacer(minLength: 8)

                    actionStrip(firstURL: firstURL)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(.horizontal, density.cardPadding)
        .padding(.vertical, density.rowVerticalPadding + 4)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: tint)
        .shadow(color: .black.opacity(reduceTransparency ? 0.06 : 0.12), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
    }

    private var statusHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func actionStrip(firstURL: URL?) -> some View {
        HStack(spacing: 8) {
            if let firstURL {
                Button {
                    StudioHaptics.selection()
                    quickLookURL = firstURL
                } label: {
                    Label("Quick Look", systemImage: "eye")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Quick Look")
                .accessibilityLabel("Quick Look")

                if let chainOutput {
                    continueInMenu(chainOutput)
                }
            }

            actions
        }
    }

    private func continueInMenu(_ chainOutput: StudioOutputChainAction) -> some View {
        Menu {
            ForEach(StudioOutputChainTarget.targets(for: outputURLs)) { target in
                Button {
                    StudioHaptics.selection()
                    chainOutput(outputURLs, target: target)
                    toast?.show(
                        "Sent to \(target.title)",
                        systemImage: target.systemImage,
                        tint: target.tint
                    )
                } label: {
                    Label(target.title, systemImage: target.systemImage)
                }
            }
        } label: {
            Label("Continue in…", systemImage: "arrow.triangle.branch")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("Continue with this output in another studio tool")
    }

    private var dragHandle: some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal")
                .font(.caption2.weight(.semibold))
            Text("Drag")
                .font(.caption2.weight(.medium))
            Image(systemName: "arrow.up.forward.square")
                .font(.caption2.weight(.medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
        }
        .help("Drag output to Finder, Mail, or another app")
        .accessibilityHidden(true)
    }

    private func dragPreviewPill(for url: URL) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.forward.square")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(url.lastPathComponent)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
    }
}
