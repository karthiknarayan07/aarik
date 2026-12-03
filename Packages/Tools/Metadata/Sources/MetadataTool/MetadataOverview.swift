import AppCore
import SwiftUI

/// Overview list of Privacy & Files actions for both Mac and iPhone.
public struct MetadataOverviewView: View {
    private let open: (MetadataAction) -> Void

    public init(open: @escaping (MetadataAction) -> Void = { _ in }) {
        self.open = open
    }

    public var body: some View {
        Form {
            Section {
                ForEach(MetadataAction.allCases) { action in
                    row(action)
                }
            } header: {
                Text("What do you want to do?")
            } footer: {
                Text("Everything stays on this device. Metadata cleaning always creates verified new copies.")
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
            .navigationTitle("Privacy & Files")
        #endif
    }

    @ViewBuilder private func row(_ action: MetadataAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: MetadataTool().id, page: action.id)) {
                MetadataActionRow(action: action)
            }
            .accessibilityIdentifier("metadata.action.\(action.id)")
        #else
            Button {
                open(action)
            } label: {
                HStack {
                    MetadataActionRow(action: action)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("metadata.action.\(action.id)")
        #endif
    }
}

struct MetadataActionRow: View {
    let action: MetadataAction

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
    public struct MetadataMacPage: View {
        private let workspace: MetadataWorkspace
        private let page: String?
        private let open: (String) -> Void

        public init(workspace: MetadataWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        public var body: some View {
            if let page, let action = MetadataAction(rawValue: page) {
                MetadataActionView(workspace: workspace, action: action)
            } else {
                MetadataOverviewView { open($0.id) }
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class MetadataIOSScene: IOSToolScene {
        private let workspace: MetadataWorkspace
        public init(workspace: MetadataWorkspace = MetadataWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { MetadataTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if let page, let action = MetadataAction(rawValue: page) {
                MetadataActionView(workspace: workspace, action: action)
            } else {
                MetadataOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
    }
#endif
