import AppCore
import Foundation
import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Tracks first-launch presentation state for the unified Mac and iOS welcome setup flow.
public enum StudioWelcomeState: Sendable {
    /// Shared `UserDefaults` key matching iOS onboarding completion and UI test launch arguments.
    public static let completedKey = "onboarding.completed"

    /// Keys written by returning Mac users before the unified welcome flow existed.
    public static let returningUserKeys: [String] = [
        ReleaseHighlightsTracker.seenVersionKey,
        "tools.disabledIDs",
        "toolUsage.pinnedToolIDs",
        "recentOutputs.entries",
        AppAppearance.defaultsKey,
    ]

    /// Returns `true` only on truly fresh Mac launches with neither completion nor returning-user history.
    public static func shouldPresentOnMacLaunch(defaults: UserDefaults = .standard) -> Bool {
        if defaults.bool(forKey: completedKey) {
            return false
        }
        for key in returningUserKeys where defaults.object(forKey: key) != nil {
            return false
        }
        return true
    }

    /// Marks the welcome setup flow completed so future launches open straight into the workspace.
    public static func markCompleted(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: completedKey)
    }
}

/// Ordered steps of the 3-step studio welcome and setup experience.
public enum StudioWelcomeStep: Int, CaseIterable, Identifiable, Sendable {
    case workspace = 0
    case appearance = 1
    case privacy = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .workspace: "Choose Your Studio Setup"
        case .appearance: "Appearance & Density"
        case .privacy: "Private & On-Device"
        }
    }

    public var subtitle: String {
        switch self {
        case .workspace:
            "Start with the workspace preset that matches your daily flow. You can toggle any suite later in Settings."
        case .appearance:
            "Adjust theme, Liquid Glass surfaces, and spacing with a live preview of your workspace."
        case .privacy:
            "\(AppInfo.displayName) runs entirely on your device with no accounts, no tracking, and verified outputs."
        }
    }

    public var systemImage: String {
        switch self {
        case .workspace: "square.grid.2x2.fill"
        case .appearance: "paintbrush.pointed.fill"
        case .privacy: "lock.shield.fill"
        }
    }

    public var tint: Color {
        switch self {
        case .workspace: .blue
        case .appearance: .indigo
        case .privacy: .green
        }
    }

    public var primaryActionTitle: String {
        switch self {
        case .workspace, .appearance: "Continue"
        case .privacy: "Get Started"
        }
    }

    public var next: StudioWelcomeStep? {
        StudioWelcomeStep(rawValue: rawValue + 1)
    }

    public var previous: StudioWelcomeStep? {
        StudioWelcomeStep(rawValue: rawValue - 1)
    }
}

/// Unified, skip-friendly 3-step Liquid Glass welcome and setup flow shared across macOS and iOS.
public struct StudioWelcomeSetupView: View {
    @Binding private var selectedPreset: ToolSetupPreset
    @Binding private var appearance: AppAppearance
    @Binding private var density: StudioDensity
    private let onRequestPhotosAccess: (@MainActor () async -> Void)?
    private let onFinish: () -> Void

    @State private var currentStep: StudioWelcomeStep = .workspace
    @State private var isRequestingPhotosAccess = false
    @State private var hasRequestedPhotosAccess = false

    @AppStorage(LiquidGlassPreference.defaultsKey) private var liquidGlassEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var systemColorScheme

    public init(
        selectedPreset: Binding<ToolSetupPreset>,
        appearance: Binding<AppAppearance>,
        density: Binding<StudioDensity>,
        onRequestPhotosAccess: (@MainActor () async -> Void)? = nil,
        onFinish: @escaping () -> Void
    ) {
        self._selectedPreset = selectedPreset
        self._appearance = appearance
        self._density = density
        self.onRequestPhotosAccess = onRequestPhotosAccess
        self.onFinish = onFinish
    }

    private var usesLiquidGlass: Bool {
        liquidGlassEnabled && LiquidGlassPreference.isEnabled(reduceTransparency: reduceTransparency)
    }

    private var previewColorScheme: ColorScheme {
        appearance.preferredColorScheme ?? systemColorScheme
    }

    private var stepTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .trailing)),
            removal: .opacity.combined(with: .move(edge: .leading))
        )
    }

    public var body: some View {
        ZStack {
            ambientBackdrop
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 12)

                ScrollView {
                    VStack(spacing: 22) {
                        stepHeader

                        stepBody
                            .id(currentStep)
                            .transition(stepTransition)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 580)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)

                Divider()
                    .opacity(0.6)

                bottomBar
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
            }
        }
        #if os(macOS)
            .frame(minWidth: 620, idealWidth: 660, minHeight: 540, idealHeight: 610)
        #endif
        .preferredColorScheme(appearance.preferredColorScheme)
        .animation(Motion.animation(.smooth(duration: 0.28), reduceMotion: reduceMotion), value: currentStep)
        .interactiveDismissDisabled()
    }

    // MARK: - Ambient Backdrop

    @ViewBuilder
    private var ambientBackdrop: some View {
        if reduceTransparency {
            Self.solidBackdropColor
        } else {
            ZStack {
                Self.solidBackdropColor
                RadialGradient(
                    colors: [
                        currentStep.tint.opacity(previewColorScheme == .dark ? 0.16 : 0.1),
                        .clear,
                    ],
                    center: .top,
                    startRadius: 20,
                    endRadius: 420
                )
            }
        }
    }

    private static var solidBackdropColor: Color {
        #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
        #else
            Color(uiColor: .systemGroupedBackground)
        #endif
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ZStack {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(currentStep.tint)
                    Text(AppInfo.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityHidden(true)

                Spacer()

                Button("Skip") {
                    StudioHaptics.selection()
                    onFinish()
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .contentShape(Capsule())
                #if os(macOS)
                    .keyboardShortcut(.cancelAction)
                #endif
                .accessibilityIdentifier("onboarding.skip")
            }

            stepProgressCapsule
        }
    }

    private var stepProgressCapsule: some View {
        HStack(spacing: 8) {
            ForEach(StudioWelcomeStep.allCases) { step in
                let isActive = step == currentStep
                let isCompleted = step.rawValue < currentStep.rawValue
                Button {
                    StudioHaptics.selection()
                    selectStep(step)
                } label: {
                    Capsule()
                        .fill(
                            isActive
                                ? currentStep.tint
                                : (isCompleted ? currentStep.tint.opacity(0.45) : Color.primary.opacity(0.18))
                        )
                        .frame(width: isActive ? 22 : 7, height: 7)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Step \(step.rawValue + 1) of \(StudioWelcomeStep.allCases.count): \(step.title)")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .studioGlassSurface(cornerRadius: 14)
        .animation(
            Motion.animation(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion),
            value: currentStep
        )
    }

    // MARK: - Header & Body Dispatch

    private var stepHeader: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                currentStep.tint.opacity(reduceTransparency ? 0.28 : 0.22),
                                currentStep.tint.opacity(0.08),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(currentStep.tint.opacity(0.28), lineWidth: 1)
                    }
                Image(systemName: currentStep.systemImage)
                    .font(.system(size: 28, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(currentStep.tint)
            }
            .frame(width: 62, height: 62)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(currentStep.title)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                Text(currentStep.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var stepBody: some View {
        switch currentStep {
        case .workspace:
            workspacePresetStep
        case .appearance:
            appearanceAndDensityStep
        case .privacy:
            privacyTrustStep
        }
    }

    // MARK: - Step 1: Workspace Presets

    private var workspacePresetStep: some View {
        VStack(spacing: 12) {
            ForEach(ToolSetupPreset.allCases) { preset in
                presetCard(for: preset)
            }
        }
    }

    private func presetTint(for preset: ToolSetupPreset) -> Color {
        switch preset {
        case .essential: .blue
        case .creator: .purple
        case .allTools: .teal
        }
    }

    private func presetScopeLabel(for preset: ToolSetupPreset) -> String {
        switch preset {
        case .essential: "3 Core Suites"
        case .creator: "5 Studio Suites"
        case .allTools: "Every Suite"
        }
    }

    private func presetCard(for preset: ToolSetupPreset) -> some View {
        let isSelected = selectedPreset == preset
        let tint = presetTint(for: preset)
        let cornerRadius = density.cardCornerRadius
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return Button {
            StudioHaptics.selection()
            let animation = Motion.animation(
                .spring(response: 0.28, dampingFraction: 0.82),
                reduceMotion: reduceMotion
            )
            withAnimation(animation) {
                selectedPreset = preset
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint, tint.opacity(0.74)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: preset.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(preset.title)
                            .font(.headline)
                            .foregroundStyle(.primary)

                        Text(presetScopeLabel(for: preset))
                            .font(.caption2.monospaced().weight(.medium))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.14), in: Capsule())
                    }

                    Text(preset.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                selectionIndicator(isSelected: isSelected, tint: tint)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGlassSurface(
                cornerRadius: cornerRadius,
                tint: isSelected ? tint : nil,
                interactive: true
            )
            .overlay {
                if isSelected {
                    shape.strokeBorder(tint, lineWidth: 2)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.preset.\(preset.rawValue)")
    }

    private func selectionIndicator(isSelected: Bool, tint: Color) -> some View {
        ZStack {
            Circle()
                .strokeBorder(isSelected ? tint : Color.primary.opacity(0.24), lineWidth: 2)
                .frame(width: 24, height: 24)

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }

    // MARK: - Step 2: Appearance & Density

    private var appearanceAndDensityStep: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Theme", systemImage: appearance.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: appearance) { _, _ in
                        StudioHaptics.selection()
                    }
                    .accessibilityIdentifier("onboarding.appearance")
                }

                Divider()
                    .opacity(0.5)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Workspace Density", systemImage: "rectangle.grid.1x2")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(density.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                    Picker("Workspace Density", selection: $density) {
                        ForEach(StudioDensity.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: density) { _, _ in
                        StudioHaptics.selection()
                    }
                    .accessibilityIdentifier("onboarding.density")

                    Text(density.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()
                    .opacity(0.5)

                Toggle(isOn: $liquidGlassEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Liquid Glass Surfaces")
                            .font(.subheadline.weight(.semibold))
                        Text(
                            reduceTransparency
                                ? "Paused while system Reduce Transparency is turned on."
                                : "Translucent studio panels with automatic contrast fallback."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: liquidGlassEnabled) { _, _ in
                    StudioHaptics.selection()
                }
                .accessibilityIdentifier("onboarding.liquidGlass")
            }
            .padding(16)
            .studioGlassSurface(cornerRadius: AppDesignTokens.panelCornerRadius)

            livePreviewSection
        }
    }

    private var livePreviewSection: some View {
        let previewShape = RoundedRectangle(cornerRadius: density.cardCornerRadius + 2, style: .continuous)
        let isDarkPreview = previewColorScheme == .dark

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Live Studio Preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                Text("\(appearance.title) · \(density.title)")
                    .font(.caption2.monospaced().weight(.medium))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: density.gridSpacing) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.indigo)
                    Text("Studio Workspace")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(usesLiquidGlass ? "Liquid Glass" : "Solid Surface")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                }
                .padding(.vertical, density.rowVerticalPadding / 2)

                HStack(spacing: density.gridSpacing) {
                    StudioBentoCard(
                        title: "Media Studio",
                        subtitle: "Fast offline tools for video and photos",
                        systemImage: "film.stack",
                        tint: .blue,
                        badge: "Ready",
                        isPinned: true
                    )

                    StudioBentoCard(
                        title: "Document Lab",
                        subtitle: "Organize pages, inspect and protect files",
                        systemImage: "doc.richtext",
                        tint: .orange,
                        badge: "Offline"
                    )
                }
            }
            .padding(density.cardPadding)
            .background {
                ZStack {
                    previewShape.fill(
                        isDarkPreview
                            ? Color(red: 0.11, green: 0.12, blue: 0.15)
                            : Color(red: 0.95, green: 0.96, blue: 0.98)
                    )
                    if !reduceTransparency {
                        LinearGradient(
                            colors: [
                                Color.indigo.opacity(isDarkPreview ? 0.18 : 0.08),
                                Color.blue.opacity(isDarkPreview ? 0.12 : 0.05),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .clipShape(previewShape)
                    }
                }
            }
            .overlay {
                previewShape.strokeBorder(
                    Color.primary.opacity(isDarkPreview ? 0.18 : 0.1),
                    lineWidth: 1
                )
            }
            .environment(\.studioDensity, density)
            .environment(\.colorScheme, previewColorScheme)
            .animation(
                Motion.animation(.snappy(duration: 0.26), reduceMotion: reduceMotion),
                value: density
            )
            .animation(
                Motion.animation(.snappy(duration: 0.26), reduceMotion: reduceMotion),
                value: previewColorScheme
            )
            .animation(
                Motion.animation(.snappy(duration: 0.26), reduceMotion: reduceMotion),
                value: liquidGlassEnabled
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live studio preview showing \(appearance.title) theme and \(density.title) density")
    }

    // MARK: - Step 3: Privacy & On-Device

    private struct TrustPillar: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
        let tint: Color
    }

    private var trustPillars: [TrustPillar] {
        [
            TrustPillar(
                id: "offline",
                symbol: "wifi.slash",
                title: "100% Offline",
                detail: "All workflows execute locally on your hardware. Nothing is uploaded to external servers.",
                tint: .blue
            ),
            TrustPillar(
                id: "no-tracking",
                symbol: "eye.slash.fill",
                title: "Zero Tracking",
                detail: "No accounts, analytics, telemetry, or ads. Your media and documents stay completely private.",
                tint: .purple
            ),
            TrustPillar(
                id: "originals-safe",
                symbol: "checkmark.seal.fill",
                title: "Originals Stay Safe — Verified Copies & Trash Only",
                detail: "Every output is verified before any change, and originals only ever move to the Trash.",
                tint: .green
            ),
        ]
    }

    private var privacyTrustStep: some View {
        VStack(spacing: 12) {
            ForEach(trustPillars) { pillar in
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(pillar.tint.opacity(reduceTransparency ? 0.24 : 0.16))
                        Image(systemName: pillar.symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(pillar.tint)
                    }
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(pillar.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(pillar.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: pillar.tint)
                .accessibilityElement(children: .combine)
            }

            if onRequestPhotosAccess != nil {
                photosPermissionCard
            }
        }
    }

    private var photosPermissionCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.pink.opacity(reduceTransparency ? 0.24 : 0.16))
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.pink)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Photos Library (Optional)")
                    .font(.subheadline.weight(.semibold))
                Text("Browse your library read-only. You can also grant or change access later in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if hasRequestedPhotosAccess {
                Label("Checked", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Button {
                    triggerPhotosAccessRequest()
                } label: {
                    if isRequestingPhotosAccess {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Allow Photos Access…")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isRequestingPhotosAccess)
                .accessibilityIdentifier("onboarding.photosAccess")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: .pink)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if let previous = currentStep.previous {
                Button {
                    StudioHaptics.selection()
                    selectStep(previous)
                } label: {
                    Label("Back", systemImage: "chevron.left")
                        .fontWeight(.medium)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("onboarding.back")
            }

            Spacer(minLength: 8)

            primaryActionButton
        }
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        if usesLiquidGlass {
            primaryActionButtonBase
                .buttonStyle(.glassProminent)
        } else {
            primaryActionButtonBase
                .buttonStyle(.borderedProminent)
        }
    }

    private var primaryActionButtonBase: some View {
        Button {
            advance()
        } label: {
            Text(currentStep.primaryActionTitle)
                .fontWeight(.semibold)
                .frame(minWidth: 132)
        }
        .controlSize(.large)
        .tint(currentStep.tint)
        #if os(macOS)
            .keyboardShortcut(.defaultAction)
        #endif
        .accessibilityIdentifier("onboarding.continue")
    }

    // MARK: - Actions

    private func selectStep(_ step: StudioWelcomeStep) {
        withAnimation(Motion.animation(.smooth(duration: 0.28), reduceMotion: reduceMotion)) {
            currentStep = step
        }
    }

    private func advance() {
        if let next = currentStep.next {
            StudioHaptics.selection()
            selectStep(next)
        } else {
            StudioHaptics.success()
            onFinish()
        }
    }

    private func triggerPhotosAccessRequest() {
        guard let onRequestPhotosAccess, !isRequestingPhotosAccess else { return }
        StudioHaptics.selection()
        isRequestingPhotosAccess = true
        Task {
            await onRequestPhotosAccess()
            isRequestingPhotosAccess = false
            hasRequestedPhotosAccess = true
        }
    }
}
