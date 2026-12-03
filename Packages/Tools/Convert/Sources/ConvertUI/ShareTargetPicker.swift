import Convert
import SwiftUI

struct ShareTargetPicker: View {
    @Binding var options: AdvancedOptions

    var body: some View {
        Picker("Target File Size", selection: $options.shareTarget) {
            ForEach(AdvancedOptions.ShareTarget.allCases) { Text($0.title).tag($0) }
        }
        if options.shareTarget == .custom {
            LabeledContent("Custom Size") {
                HStack {
                    TextField("Size in MB", value: $options.customTargetMB, format: .number)
                        .multilineTextAlignment(.trailing)
                    Text("MB").foregroundStyle(.secondary)
                }
            }
        }
        if options.shareTarget != .none {
            Text("The video bit rate is adjusted to fit. Copied audio and metadata also use space.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
