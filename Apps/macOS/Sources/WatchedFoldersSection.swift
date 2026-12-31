import AppCore
import AppServices
import SwiftUI
import UniformTypeIdentifiers

/// Settings tab / section for Autopilot Watched Folders.
struct WatchedFoldersSettingsTab: View {
    @Bindable var watcher: FolderWatcher
    @State private var isChoosingFolder = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                if watcher.rules.isEmpty {
                    Text(
                        "No watched folders yet. Add Desktop, Downloads, or any folder to process new files automatically."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                } else {
                    ForEach(watcher.rules) { rule in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(
                                    isOn: Binding(
                                        get: { rule.isEnabled },
                                        set: { _ in watcher.toggleRule(id: rule.id) }
                                    )
                                ) {
                                    Label(rule.displayName, systemImage: "folder.fill")
                                        .font(.headline)
                                }
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    watcher.removeRule(id: rule.id)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.red)
                            }
                            Picker(
                                "Action",
                                selection: Binding(
                                    get: { rule.action },
                                    set: { watcher.updateAction(id: rule.id, action: $0) }
                                )
                            ) {
                                ForEach(WatchedFolderAction.allCases) { action in
                                    Text(action.title).tag(action)
                                }
                            }
                            .labelsHidden()
                            Text(rule.action.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
                Button("Add Watched Folder…", systemImage: "folder.badge.plus") {
                    isChoosingFolder = true
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Autopilot Folders")
            } footer: {
                Text(
                    "Existing files in a folder are left alone. Only newly added, finished files are queued automatically."
                )
            }

            if let summary = watcher.lastTriggeredSummary {
                Section("Recent Activity") {
                    LabeledContent("Last Picked Up", value: summary)
                    LabeledContent("Total Queued", value: "\(watcher.processedCount)")
                }
            }
        }
        .formStyle(.grouped)
        .studioFileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do {
                    try watcher.addFolder(url: url, action: .shrinkMedia)
                    errorMessage = nil
                } catch {
                    errorMessage = error.localizedDescription
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }
}
