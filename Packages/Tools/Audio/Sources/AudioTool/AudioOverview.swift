import AppCore
import SwiftUI

public struct AudioOverviewView: View {
    private let open: (AudioAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?
    @State private var isDropTargeted = false

    public init(open: @escaping (AudioAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    public var body: some View {
        Form {
            #if os(macOS)
                if onDropFiles != nil {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "waveform.badge.plus")
                                .font(.title2)
                                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.teal)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Drop Audio or Video to Start")
                                    .font(.headline)
                                Text("Opens offline transcription immediately; switch actions anytime.")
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
                ForEach(AudioAction.allCases) { action in
                    row(action)
                }
            } header: {
                Text("Audio Actions")
            } footer: {
                Text("Audio and video stay on this device. Every result is a new copy or transcript.")
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
            .navigationTitle("Audio")
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropFiles else { return false }
            let supported = urls.filter(AudioWorkspace.isSupported)
            guard !supported.isEmpty else { return false }
            onDropFiles(supported)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    @ViewBuilder private func row(_ action: AudioAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: AudioTool().id, page: action.id)) {
                AudioActionRow(action: action)
            }
            .accessibilityIdentifier("audio.action.\(action.id)")
        #else
            Button {
                open(action)
            } label: {
                HStack {
                    AudioActionRow(action: action)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("audio.action.\(action.id)")
        #endif
    }
}

struct AudioActionRow: View {
    let action: AudioAction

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
    public struct AudioMacPage: View {
        private let workspace: AudioWorkspace
        private let page: String?
        private let open: (String) -> Void

        public init(workspace: AudioWorkspace, page: String?, open: @escaping (String) -> Void) {
            self.workspace = workspace
            self.page = page
            self.open = open
        }

        public var body: some View {
            if let page, let action = AudioAction(rawValue: page) {
                AudioActionView(workspace: workspace, action: action)
            } else {
                AudioOverviewView(
                    open: { open($0.id) },
                    onDropFiles: { urls in
                        workspace.receive(urls: urls, action: .transcribe)
                        open(AudioAction.transcribe.id)
                    })
            }
        }
    }
#endif

#if os(iOS)
    @MainActor
    public final class AudioIOSScene: IOSToolScene {
        private let workspace: AudioWorkspace
        public init(workspace: AudioWorkspace = AudioWorkspace()) {
            self.workspace = workspace
        }
        public var tool: any Tool { AudioTool() }
        @ViewBuilder public func destination(page: String?) -> some View {
            if let page, let action = AudioAction(rawValue: page) {
                AudioActionView(workspace: workspace, action: action)
            } else {
                AudioOverviewView()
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
            workspace.receive(urls: urls, action: .transcribe)
        }
    }
#endif
