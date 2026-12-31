import AppCore
import SwiftUI
import UniformTypeIdentifiers

/// The PDF actions grouped into 4 scannable workflows, with direct drag-and-drop routing on macOS.
public struct PDFOverviewView: View {
    private let open: (PDFAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?
    @State private var isDropTargeted = false

    /// `open` is how the Mac window selects an action; on iPhone each row pushes its own screen.
    public init(open: @escaping (PDFAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    private static let sections: [(title: String, actions: [PDFAction])] = [
        ("Inspect & Organize", [.compare, .organize, .compress, .ocr, .batchOCR, .extract]),
        ("Combine & Split", [.merge, .split, .rotate]),
        ("Convert", [.imagesToPDF, .pdfToImages, .docToPDF]),
        ("Protect & Mark", [.lock, .unlock, .fillForm, .sign, .watermark, .pageNumbers, .redact]),
    ]

    public var body: some View {
        Form {
            #if os(iOS)
                Section("Quick Capture") {
                    NavigationLink(value: ToolRoute(toolID: DocumentTool().id, page: "scan")) {
                        Label("Scan Document", systemImage: "doc.viewfinder")
                    }
                    .accessibilityIdentifier("pdf.action.scan")
                }
            #else
                if onDropFiles != nil {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.title2)
                                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Drop PDFs or Images to Start")
                                    .font(.headline)
                                Text("One PDF opens Compress, multiple PDFs open Merge, images open Images to PDF.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                }
            #endif

            ForEach(Self.sections, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.actions) { action in
                        row(action)
                    }
                }
            }

            Section {
                Text(
                    "PDFs stay on this device. Each result is a copy; you can choose to replace an original afterward."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
        #if os(iOS)
            .navigationTitle("PDF")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropFiles, !urls.isEmpty else { return false }
            onDropFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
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
                PDFOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
                        if !pdfs.isEmpty {
                            let target: PDFAction = pdfs.count >= 2 ? .merge : .compress
                            workspace.receive(PDFServiceRequest(action: target, urls: pdfs))
                            open(target.id)
                            return
                        }
                        let images = urls.filter {
                            UTType(filenameExtension: $0.pathExtension.lowercased())?.conforms(to: .image) == true
                        }
                        if !images.isEmpty {
                            workspace.model(for: .imagesToPDF).add(images)
                            open(PDFAction.imagesToPDF.id)
                        }
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class PDFIOSScene: IOSToolScene {
        private let workspace: PDFWorkspace
        private let scanner = PDFScanModel()
        public init(workspace: PDFWorkspace = PDFWorkspace()) {
            self.workspace = workspace
        }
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
