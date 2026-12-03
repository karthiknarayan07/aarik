import AppCore
import SwiftUI

/// Overview list for the Clean & Dedupe tool on Mac and iPhone.
public struct CleanerOverviewView: View {
    private let open: (CleanerAction) -> Void

    public init(open: @escaping (CleanerAction) -> Void = { _ in }) {
        self.open = open
    }

    public var body: some View {
        Form {
            Section {
                ForEach(CleanerAction.allCases) { action in
                    row(action)
                }
            } header: {
                Text("What do you want to clean?")
            } footer: {
                Text(
                    "All scanning runs offline. Nothing is ever deleted automatically — items go only to Trash after you confirm."
                )
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
            .navigationTitle("Clean & Dedupe")
        #endif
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
            if let page, let action = CleanerAction(rawValue: page) {
                CleanerActionView(workspace: workspace, action: action)
            } else {
                CleanerOverviewView { open($0.id) }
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
            if let page, let action = CleanerAction(rawValue: page) {
                CleanerActionView(workspace: workspace, action: action)
            } else {
                CleanerOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
    }
#endif
