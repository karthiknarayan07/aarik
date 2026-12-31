#if os(iOS)
    import AppCore
    import AppUI
    import Convert
    import MediaEngine
    import SwiftUI

    /// 1-tap horizontal Liquid Glass pills for picking a video share target size on iPhone without nested pickers.
    struct IOSVideoTargetSizePills: View {
        @Binding var options: AdvancedOptions
        var onQuickStart: (() -> Void)? = nil

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            VStack(alignment: .leading, spacing: density == .compact ? 8 : 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AdvancedOptions.ShareTarget.allCases) { target in
                            targetPill(target)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .animation(Motion.animation(.snappy, reduceMotion: reduceMotion), value: options.shareTarget)

                if options.shareTarget == .custom {
                    HStack {
                        Text("Custom Limit")
                            .font(.subheadline)
                        Spacer()
                        TextField("MB", value: $options.customTargetMB, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 84)
                        Text("MB")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if options.shareTarget != .none {
                    HStack(spacing: 10) {
                        Text("Bit rate adjusts to fit. Audio and metadata also use space.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let onQuickStart {
                            Spacer(minLength: 4)
                            Button {
                                StudioHaptics.lightImpact()
                                onQuickStart()
                            } label: {
                                Label("Start", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .accessibilityLabel("Start conversion with \(options.shareTarget.title)")
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }

        private func shortTitle(for target: AdvancedOptions.ShareTarget) -> String {
            switch target {
            case .none: "No Limit"
            case .discord: "Discord 10 MB"
            case .whatsApp: "WhatsApp 16 MB"
            case .email: "Email 25 MB"
            case .custom: "Custom"
            }
        }

        private func targetPill(_ target: AdvancedOptions.ShareTarget) -> some View {
            let isSelected = options.shareTarget == target
            return Button {
                StudioHaptics.selection()
                withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                    options.shareTarget = target
                }
            } label: {
                Text(shortTitle(for: target))
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, density.rowVerticalPadding)
                    .background(
                        Capsule()
                            .fill(
                                isSelected
                                    ? Color.accentColor.opacity(reduceTransparency ? 0.22 : 0.16)
                                    : Color.primary.opacity(0.06)
                            )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.1),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    )
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(target.title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("iosShareTarget.\(target.rawValue)")
        }
    }

    /// 1-tap quick image preset cards so iPhone users pick a ready-to-share target in one tap instead of nested menus.
    struct IOSImageQuickPresetPills: View {
        @Binding var options: ImageAdvancedOptions
        var onQuickStart: (() -> Void)? = nil

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private enum QuickPreset: String, CaseIterable, Identifiable {
            case balancedHEIC
            case web5MP
            case chat500KB
            case mail1MB

            var id: Self { self }

            var title: String {
                switch self {
                case .balancedHEIC: "12 MP HEIC"
                case .web5MP: "5 MP Web"
                case .chat500KB: "Under 500 KB"
                case .mail1MB: "Under 1 MB"
                }
            }

            var subtitle: String {
                switch self {
                case .balancedHEIC: "Sharp · 80%"
                case .web5MP: "JPEG · 75%"
                case .chat500KB: "Chat-ready"
                case .mail1MB: "Email-ready"
                }
            }

            var systemImage: String {
                switch self {
                case .balancedHEIC: "sparkles"
                case .web5MP: "globe"
                case .chat500KB: "message.fill"
                case .mail1MB: "envelope.fill"
                }
            }

            func matches(_ options: ImageAdvancedOptions) -> Bool {
                switch self {
                case .balancedHEIC:
                    return options.resolution == .mp12 && options.format == .heic && options.targetSize == .off
                        && !options.isLossless
                case .web5MP:
                    return options.resolution == .mp5 && options.format == .jpeg && options.targetSize == .off
                        && !options.isLossless
                case .chat500KB:
                    return options.targetSize == .kb500 && !options.isLossless
                case .mail1MB:
                    return options.targetSize == .mb1 && !options.isLossless
                }
            }

            func apply(to options: inout ImageAdvancedOptions) {
                options.isLossless = false
                switch self {
                case .balancedHEIC:
                    options.resolution = .mp12
                    options.format = .heic
                    options.qualityPercent = 80
                    options.targetSize = .off
                case .web5MP:
                    options.resolution = .mp5
                    options.format = .jpeg
                    options.qualityPercent = 75
                    options.targetSize = .off
                case .chat500KB:
                    options.resolution = .mp5
                    options.format = .heic
                    options.qualityPercent = 75
                    options.targetSize = .kb500
                case .mail1MB:
                    options.resolution = .mp12
                    options.format = .heic
                    options.qualityPercent = 80
                    options.targetSize = .mb1
                }
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(QuickPreset.allCases) { preset in
                            presetCard(preset)
                        }
                    }
                    .padding(.vertical, 2)
                }

                if let onQuickStart {
                    Button {
                        StudioHaptics.lightImpact()
                        onQuickStart()
                    } label: {
                        Label("Shrink Now", systemImage: "bolt.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("iosImageQuickStart")
                }
            }
            .padding(.vertical, 2)
        }

        private func presetCard(_ preset: QuickPreset) -> some View {
            let isSelected = preset.matches(options)
            return Button {
                StudioHaptics.selection()
                withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                    preset.apply(to: &options)
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: preset.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        Text(preset.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                    }
                    Text(preset.subtitle)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 11)
                .padding(.vertical, density.rowVerticalPadding + 2)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            isSelected
                                ? Color.accentColor.opacity(reduceTransparency ? 0.22 : 0.16)
                                : Color.primary.opacity(0.05)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.1),
                            lineWidth: isSelected ? 1.5 : 1
                        )
                )
                .contentShape(.rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(preset.title), \(preset.subtitle)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("iosImageQuickPreset.\(preset.rawValue)")
        }
    }

    /// 1-tap horizontal pills for picking an image target file size limit without opening nested pickers.
    struct IOSImageTargetSizePills: View {
        @Binding var options: ImageAdvancedOptions

        @Environment(\.studioDensity) private var density
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ImageAdvancedOptions.TargetSize.allCases) { target in
                            pill(for: target)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .animation(Motion.animation(.snappy, reduceMotion: reduceMotion), value: options.targetSize)

                if options.targetSize == .custom {
                    HStack {
                        Text("Target Limit")
                            .font(.subheadline)
                        Spacer()
                        TextField("KB", value: $options.customTargetKB, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 90)
                        Text("KB")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)
        }

        private func shortTitle(for target: ImageAdvancedOptions.TargetSize) -> String {
            switch target {
            case .off: "No Limit"
            case .kb200: "200 KB"
            case .kb500: "500 KB"
            case .mb1: "1 MB"
            case .mb2: "2 MB"
            case .custom: "Custom"
            }
        }

        private func pill(for target: ImageAdvancedOptions.TargetSize) -> some View {
            let isSelected = options.targetSize == target
            return Button {
                StudioHaptics.selection()
                withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                    options.targetSize = target
                }
            } label: {
                Text(shortTitle(for: target))
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, density.rowVerticalPadding)
                    .background(
                        Capsule()
                            .fill(
                                isSelected
                                    ? Color.accentColor.opacity(reduceTransparency ? 0.22 : 0.16)
                                    : Color.primary.opacity(0.06)
                            )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.1),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    )
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(target.title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("iosImageTarget.\(target.rawValue)")
        }
    }
#endif
