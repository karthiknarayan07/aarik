import AppUI
import Convert
import MediaEngine
import SwiftUI
import UniformTypeIdentifiers

/// 1-click horizontal capsule bar for supported image output formats plus 1-tap quality presets alongside the slider.
public struct QuickImageFormatBar: View {
    @Binding var options: ImageAdvancedOptions
    let sourceUTI: String
    let showsQualityDetails: Bool

    @State private var showsQualityGuide = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        options: Binding<ImageAdvancedOptions>,
        sourceUTI: String = UTType.heic.identifier,
        showsQualityDetails: Bool = false
    ) {
        self._options = options
        self.sourceUTI = sourceUTI
        self.showsQualityDetails = showsQualityDetails
    }

    private var availableFormats: [ImageOutputFormat] {
        ImageOutputFormat.allCases.filter(\.isEncodingSupported)
    }

    private var effectiveFormat: ImageOutputFormat {
        options.format.resolvedFormat(sourceUTI: sourceUTI)
    }

    private var supportsLossyQuality: Bool {
        !options.isLossless && effectiveFormat.supportsLossyQuality
    }

    private var qualityTier: ImageAdvancedOptions.QualityTier {
        ImageAdvancedOptions.qualityTier(percent: options.qualityPercent)
    }

    private var tierTint: Color {
        switch qualityTier {
        case .compact: .orange
        case .recommended: .green
        case .highDetail: .blue
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Format")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(
                        options.format == .keepOriginal
                            ? "Keep (\(effectiveFormat.title))" : options.format.title
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(availableFormats) { format in
                            formatPill(format)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .animation(Motion.animation(.snappy, reduceMotion: reduceMotion), value: options.format)
                .sensoryFeedback(.selection, trigger: options.format)
            }

            if supportsLossyQuality {
                Divider()
                qualityControls
            } else if options.isLossless && effectiveFormat.supportsLossless {
                Divider()
                HStack {
                    Label("Lossless compression is on", systemImage: "checkmark.seal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Quality") {
                        withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                            options.isLossless = false
                        }
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var qualityControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Quality")
                    .font(.subheadline.weight(.medium))
                Text(qualityTier.title)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tierTint.opacity(0.16), in: .capsule)
                    .foregroundStyle(tierTint)
                Spacer()
                Text("\(Int(options.qualityPercent.rounded()))%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(spacing: 6) {
                ForEach(QuickImageQualityPreset.allCases) { preset in
                    qualityPill(preset)
                }
            }
            .animation(Motion.animation(.snappy, reduceMotion: reduceMotion), value: options.matchingQuickQuality)
            .sensoryFeedback(.selection, trigger: options.matchingQuickQuality)

            Slider(
                value: $options.qualityPercent,
                in: ImageAdvancedOptions.minimumQualityPercent...ImageAdvancedOptions.maximumQualityPercent,
                step: 5
            ) {
                Text("Quality")
            }
            .accessibilityLabel("Image compression quality")
            .accessibilityValue("\(qualityTier.title), \(Int(options.qualityPercent.rounded())) percent")

            if showsQualityDetails {
                HStack {
                    Text("Smaller file")
                    Spacer()
                    Text("Maximum detail")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                Text(qualityTier.advice)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                        showsQualityGuide.toggle()
                    }
                } label: {
                    Label(
                        showsQualityGuide ? "Hide quality guide" : "How to choose quality",
                        systemImage: showsQualityGuide ? "info.circle.fill" : "info.circle"
                    )
                    .font(.caption)
                }
                .buttonStyle(.borderless)

                if showsQualityGuide {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Quality 80% matches original sharpness for almost all camera photos.")
                        Text("Use 60–75% for web uploads, and 90–100% for heavy editing or printing.")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func formatPill(_ format: ImageOutputFormat) -> some View {
        let isSelected = options.format == format
        return Button {
            withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                options.format = format
            }
        } label: {
            Text(format.quickPillTitle)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.09),
                            lineWidth: isSelected ? 1.5 : 1
                        )
                )
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help("Output format: \(format.title)")
        .accessibilityLabel(format.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("quickImageFormat.\(format.rawValue)")
    }

    private func qualityPill(_ preset: QuickImageQualityPreset) -> some View {
        let isSelected = options.matchingQuickQuality == preset
        return Button {
            withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                options.apply(quickQuality: preset)
            }
        } label: {
            Text(preset.pillLabel)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.09),
                            lineWidth: isSelected ? 1.5 : 1
                        )
                )
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help("Set image quality to \(preset.pillLabel)")
        .accessibilityLabel(preset.pillLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("quickImageQuality.\(preset.rawValue)")
    }
}
