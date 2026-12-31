import AppCore
import SwiftUI

/// Overview list for the Clean & Dedupe tool on Mac and iPhone.
public struct CleanerOverviewView: View {
    private let open: (CleanerAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?
    @State private var isDropTargeted = false

    public init(open: @escaping (CleanerAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    public var body: some View {
        Form {
            #if os(macOS)
                if onDropFiles != nil {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.badge.minus")
                                .font(.title2)
                                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Drop Folders to Scan for Duplicates")
                                    .font(.headline)
                                Text("Finds exact copies and near-identical bursts; originals only go to Trash.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                }
            #endif
            Section {
                ForEach(CleanerAction.allCases) { action in
                    row(action)
                }
            } header: {
                Text("Cleanup Tools")
            } footer: {
                Text(
                    "All scanning runs offline. Nothing is deleted automatically — items move to Trash only "
                        + "after you confirm."
                )
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
            .navigationTitle("Clean & Dedupe")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropFiles, !urls.isEmpty else { return false }
            onDropFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    @ViewBuilder private func row(_ action: CleanerAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: CleanerTool().id, page: action.id)) {
                CleanerActionRow(action: action)
            }
            .accessibilityIdentifier("cleaner.action.\(action.id)")
        #else
            Button {
                open(action)
            } label: {
                HStack {
                    CleanerActionRow(action: action)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cleaner.action.\(action.id)")
        #endif
    }
}

struct CleanerActionRow: View {
    let action: CleanerAction

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: action.systemImage)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(action.color.gradient, in: .rect(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title).font(.headline)
                Text(action.summary).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

#if os(macOS)
    public struct CleanerMacPage: View {
        private let workspace: CleanerWorkspace
        private let page: String?
        private let open: (String) -> Void

        public init(workspace: CleanerWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        public var body: some View {
            if let page, let action = CleanerAction.from(page: page) {
                CleanerActionView(workspace: workspace, action: action)
            } else {
                CleanerOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        workspace.receive(urls: urls, action: .duplicates)
                        open(CleanerAction.duplicates.id)
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class CleanerIOSScene: IOSToolScene {
        private let workspace: CleanerWorkspace
        public init(workspace: CleanerWorkspace = CleanerWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { CleanerTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if let page, let action = CleanerAction.from(page: page) {
                CleanerActionView(workspace: workspace, action: action)
            } else {
                CleanerOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
    }
#endif
