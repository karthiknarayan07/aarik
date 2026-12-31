import Convert
import AppCore
import AppUI
import MediaEngine
import SwiftUI

/// The Convert part of the inspector, as `Form` sections: quality, Advanced, metadata and Save To.
/// It takes sizes and inventories only, so it knows nothing about where the videos come from.
///
/// `preset` is the selection's preset: the one its videos share, nil when they differ ("Mixed"). Choosing one
/// applies to every selected video; the caller decides what that means (spec 8.2: a per-video override).
public struct ConvertInspector: View {
    let sources: [InspectorSource]
    @Binding var preset: Preset?
    @Binding var advanced: AdvancedOptions
    @Binding var saveLocation: SaveLocation

    public init(
        sources: [InspectorSource], preset: Binding<Preset?>, advanced: Binding<AdvancedOptions>,
        saveLocation: Binding<SaveLocation>
    ) {
        self.sources = sources
        self._preset = preset
        self._advanced = advanced
        self._saveLocation = saveLocation
    }

    private var single: InspectorSource? { sources.count == 1 ? sources[0] : nil }

    private var decision: PlanDecision? {
        single.map {
            SavingsCalculator.decision(
                byteSize: $0.byteSize, inventory: $0.inventory, preset: $0.preset, custom: advanced.spec)
        }
    }

    private var control: PresetControl { PresetControl(shared: preset, isCustom: advanced.isEnabled) }

    /// Single video pill selection; nil while custom settings are on.
    private func singlePillSelection(for single: InspectorSource) -> Binding<Preset?> {
        Binding {
            advanced.isEnabled ? nil : single.preset
        } set: { chosen in
            guard let chosen, let resolved = control.preset(choosing: .preset(chosen)) else { return }
            preset = resolved
        }
    }

    /// Multi-video pill selection; nil when mixed or while custom settings are on.
    private var multiPillSelection: Binding<Preset?> {
        Binding {
            control.isEnabled ? control.shared : nil
        } set: { chosen in
            guard let chosen, let resolved = control.preset(choosing: .preset(chosen)) else { return }
            preset = resolved
        }
    }

    public var body: some View {
        Section("Quality") {
            if let single {
                let estimates = SavingsCalculator.estimates(byteSize: single.byteSize, inventory: single.inventory)
                QuickPresetPillsView(
                    selection: singlePillSelection(for: single),
                    isDisabled: advanced.isEnabled,
                    help: control.help,
                    subtitle: { preset in
                        estimates.first(where: { $0.preset == preset })
                            .map(PresetQuickHint.subtitle(for:)) ?? preset.quickSubtitle
                    }
                )
                LabeledContent("Original", value: ByteFormat.string(single.byteSize))
                    .monospacedDigit()
                if !advanced.isEnabled,
                    let active = estimates.first(where: { $0.preset == single.preset })
                {
                    let option = PresetOption(estimate: active, inventory: single.inventory)
                    LabeledContent(option.name, value: option.detail)
                        .monospacedDigit()
                }
            } else {
                SelectionTotals(sources: sources, custom: advanced.spec)
                QuickPresetPillsView(
                    selection: multiPillSelection,
                    isDisabled: !control.isEnabled,
                    help: control.help,
                    showsMixedHint: control.shared == nil && control.isEnabled,
                    subtitle: { preset in
                        PresetQuickHint.bulkSubtitle(for: preset, sources: sources)
                    }
                )
            }
        }
        Section {
            AdvancedSettingsView(
                options: $advanced, decision: decision, byteSize: single?.byteSize ?? 0,
                locksFrameRate: sources.contains { ConvertPlanner.locksFrameRate($0.inventory) },
                isMultiple: sources.count > 1)
        }
        if let decision {
            Section("What Happens to Metadata") {
                switch decision {
                case .convert(_, _, let predicted):
                    MetadataSummary(report: predicted)
                case .keptAsIs(let reason, _):
                    Label("Kept as is: \(reason)", systemImage: "equal.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
        Section("Save To") {
            SaveDestinationPicker(location: $saveLocation)
        }
    }
}

/// Totals for a multi-selection, over the files that can be converted now (as the queue button counts them), each
/// with its own preset.
private struct SelectionTotals: View {
    let sources: [InspectorSource]
    let custom: DownscaleSpec?

    var body: some View {
        let available = sources.filter(\.isAvailable)
        let total = available.reduce(Int64(0)) { $0 + $1.byteSize }
        let freed = SavingsCalculator.couldFreeBytes(
            for: available.map { (source: $0.savings, preset: $0.preset) }, custom: custom)
        let losing = LossCheck.losses(
            for: available.enumerated().map { (id: $0.offset, source: $0.element.savings, preset: $0.element.preset) },
            custom: custom
        ).count
        let missing = sources.count - available.count
        LabeledContent(available.count == 1 ? "1 video" : "\(available.count) videos", value: ByteFormat.string(total))
        LabeledContent("Could Free About", value: ByteFormat.string(freed))
        if losing > 0 {
            StatusLabel(
                losing == 1 ? "1 video will lose metadata" : "\(losing) videos will lose metadata",
                systemImage: "exclamationmark.triangle", tint: .orange)
        }
        if missing > 0 {
            StatusLabel(
                missing == 1 ? "1 missing file is skipped" : "\(missing) missing files are skipped",
                systemImage: "exclamationmark.circle", tint: .orange)
        }
    }
}
