import AppUI
import Convert
import SwiftUI

/// Side-by-side 1-click rounded pill cards for choosing a video conversion preset with live savings hints.
public struct QuickPresetPillsView: View {
    @Binding var selection: Preset?
    let isDisabled: Bool
    let help: String?
    let showsMixedHint: Bool
    let subtitle: (Preset) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        selection: Binding<Preset?>,
        isDisabled: Bool = false,
        help: String? = nil,
        showsMixedHint: Bool = false,
        subtitle: @escaping (Preset) -> String = { $0.quickSubtitle }
    ) {
        self._selection = selection
        self.isDisabled = isDisabled
        self.help = help
        self.showsMixedHint = showsMixedHint
        self.subtitle = subtitle
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(Preset.allCases, id: \.self) { preset in
                    pill(for: preset)
                }
            }
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.45 : 1)
            .animation(Motion.animation(.snappy, reduceMotion: reduceMotion), value: selection)
            .sensoryFeedback(.selection, trigger: selection)

            if showsMixedHint {
                Text("Mixed presets — choose one to apply to all")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func pill(for preset: Preset) -> some View {
        let isSelected = !isDisabled && selection == preset
        let hint = subtitle(preset)
        return Button {
            withAnimation(Motion.animation(.snappy, reduceMotion: reduceMotion)) {
                selection = preset
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: preset.systemImage)
                    .font(.callout.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(preset.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.09),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help(help ?? "Use the \(preset.displayName) preset")
        .accessibilityLabel("\(preset.displayName), \(hint)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("quickPreset.\(preset.rawValue)")
    }
}
