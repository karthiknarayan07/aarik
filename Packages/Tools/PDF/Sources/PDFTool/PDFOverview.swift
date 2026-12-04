import AppCore
import SwiftUI

/// The five actions as a native grouped list: a tinted symbol, the title and what it does.
public struct PDFOverviewView: View {
    private let open: (PDFAction) -> Void

    /// `open` is how the Mac window selects an action; on iPhone each row pushes its own screen.
    public init(open: @escaping (PDFAction) -> Void = { _ in }) { self.open = open }

    public var body: some View {
        Form {
            Section {
                #if os(iOS)
                    NavigationLink(value: ToolRoute(toolID: DocumentTool().id, page: "scan")) {
                        Label("Scan Document", systemImage: "doc.viewfinder")
                    }
                    .accessibilityIdentifier("pdf.action.scan")
                #endif
                ForEach(PDFAction.allCases) { action in
                    row(action)
                }
            } header: {
                Text("What do you want to do?")
            } footer: {
                Text(
                    "PDFs stay on this device. Each result is a copy; you can choose to replace an original afterward.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("PDF")
    }

    @ViewBuilder private func row(_ action: PDFAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: DocumentTool().id, page: action.id)) {
                PDFActionRow(action: action)
            }
            .accessibilityIdentifier("pdf.action.\(action.id)")
        #else
            Button {
                open(action)
            } label: {
                HStack {
                    PDFActionRow(action: action)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pdf.action.\(action.id)")
        #endif
    }
}

struct PDFActionRow: View {
    let action: PDFAction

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
    /// What the Mac window shows for the PDF group: the overview, or one action by the sidebar's page id.
    public struct PDFMacPage: View {
        private let workspace: PDFWorkspace
        private let page: String?
        private let open: (String) -> Void

        public init(workspace: PDFWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        public var body: some View {
            if let page, let action = PDFAction(rawValue: page) {
                PDFActionView(workspace: workspace, action: action)
            } else {
                PDFOverviewView { open($0.id) }
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class PDFIOSScene: IOSToolScene {
        private let workspace = PDFWorkspace()
        private let scanner = PDFScanModel()
        public init() {}
        public var tool: any Tool { DocumentTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if page == "scan" {
                PDFScanView(model: scanner)
            } else if let page, let action = PDFAction(rawValue: page) {
                PDFActionView(workspace: workspace, action: action)
            } else {
                PDFOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
        public func receive(_ inputs: [MediaInput]) {
            let urls = inputs.compactMap { input -> URL? in
                if case .file(let url) = input { return url }
                return nil
            }
            guard !urls.isEmpty else { return }
            let action: PDFAction = urls.count >= 2 ? .merge : .compress
            workspace.receive(PDFServiceRequest(action: action, urls: urls))
        }
    }
#endif
