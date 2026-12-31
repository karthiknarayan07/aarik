import AppCore
import SwiftUI

public struct FileLabOverviewView: View {
    private let open: (FileLabAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?
    @State private var isDropTargeted = false

    public init(open: @escaping (FileLabAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    public var body: some View {
        Form {
            #if os(macOS)
                if onDropFiles != nil {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "archivebox.fill")
                                .font(.title2)
                                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.indigo)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Drop Files or Folders to Start")
                                    .font(.headline)
                                Text("Drop a file to hash or archive, or drop an .aar vault to unlock it.")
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
                ForEach([FileLabAction.archive, .qrStudio, .checksum]) { action in
                    row(action)
                }
            } header: {
                Text("File Utilities")
            } footer: {
                Text("Clean archives, QR tools, and streaming SHA-256/512 verification run offline on your device.")
            }
            Section {
                row(.imageStudio)
                row(.batchResize)
                row(.colorPalette)
                row(.photoCollage)
                row(.videoStoryboard)
                row(.videoCrop)
            } header: {
                Text("Image & Media Studio")
            } footer: {
                Text(
                    "Remove backgrounds, batch resize, extract palettes & icons, compose collages, "
                        + "build video storyboards, or crop & watermark videos offline."
                )
            }
            Section {
                row(.devUtils)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(DevTextUtilityMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(FileLabAction.devUtils.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(FileLabAction.devUtils.color.opacity(0.12), in: .capsule)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Developer Utilities")
            } footer: {
                Text(
                    "Format JSON, encode Base64 or URLs, inspect JWTs without signature verification, "
                        + "convert timestamps, and generate UUIDs offline."
                )
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
            .navigationTitle("File & Dev Lab")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropFiles, !urls.isEmpty else { return false }
            onDropFiles(urls)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    @ViewBuilder private func row(_ action: FileLabAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: FileLabTool().id, page: action.id)) {
                FileLabActionRow(action: action)
            }
            .accessibilityIdentifier("filelab.action.\(action.id)")
        #else
            Button {
                open(action)
            } label: {
                HStack {
                    FileLabActionRow(action: action)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("filelab.action.\(action.id)")
        #endif
    }
}

struct FileLabActionRow: View {
    let action: FileLabAction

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
    public struct FileLabMacPage: View {
        private let workspace: FileLabWorkspace
        private let page: String?
        private let open: (String) -> Void

        public init(workspace: FileLabWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        public var body: some View {
            if let page, let action = FileLabAction(rawValue: page) {
                FileLabActionView(workspace: workspace, action: action)
            } else {
                FileLabOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        workspace.receive(urls: urls, action: .archive)
                        open(FileLabAction.archive.id)
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class FileLabIOSScene: IOSToolScene {
        private let workspace: FileLabWorkspace
        public init(workspace: FileLabWorkspace = FileLabWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { FileLabTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if let page, let action = FileLabAction(rawValue: page) {
                FileLabActionView(workspace: workspace, action: action)
            } else {
                FileLabOverviewView()
            }
        }
        public func summary() -> some View { EmptyView() }
        public func search(query: String) -> some View { EmptyView() }
    }
#endif
