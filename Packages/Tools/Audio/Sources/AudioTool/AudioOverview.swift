import AppCore
import SwiftUI

/// Visual Bento card gallery for the Audio actions on Mac and iPhone.
public struct AudioOverviewView: View {
    private let open: (AudioAction) -> Void
    private let onDropFiles: (([URL]) -> Void)?

    @Environment(\.studioDensity) private var density
    @State private var isDropTargeted = false

    public init(open: @escaping (AudioAction) -> Void = { _ in }, onDropFiles: (([URL]) -> Void)? = nil) {
        self.open = open
        self.onDropFiles = onDropFiles
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 220), spacing: density.gridSpacing)]
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                #if os(macOS)
                    if onDropFiles != nil {
                        StudioHeroDropCanvas(
                            title: "Drop Audio or Video to Start",
                            subtitle: "Opens offline transcription immediately; switch actions anytime.",
                            systemImage: "waveform.badge.plus",
                            tint: .teal,
                            badges: ["M4A", "MP3", "WAV", "MP4"],
                            primaryButtonTitle: "Transcribe Audio",
                            isTargeted: isDropTargeted,
                            onPrimaryAction: { open(.transcribe) }
                        )
                    }
                #endif

                VStack(alignment: .leading, spacing: density.gridSpacing) {
                    HStack(spacing: 8) {
                        Text("Audio Actions")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("\(AudioAction.allCases.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary.opacity(0.6), in: Capsule())
                    }

                    LazyVGrid(columns: gridColumns, spacing: density.gridSpacing) {
                        ForEach(AudioAction.allCases) { action in
                            actionTile(action)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Audio and video stay on this device. Every result is a new copy or transcript.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            .padding(density.cardPadding)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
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

    @ViewBuilder private func actionTile(_ action: AudioAction) -> some View {
        #if os(iOS)
            NavigationLink(value: ToolRoute(toolID: AudioTool().id, page: action.id)) {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("audio.action.\(action.id)")
        #else
            Button {
                StudioHaptics.selection()
                open(action)
            } label: {
                StudioBentoCard(
                    title: action.title,
                    subtitle: action.summary,
                    systemImage: action.systemImage,
                    tint: action.color
                )
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("audio.action.\(action.id)")
        #endif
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
        public func reset(page: String?) {
            workspace.reset(page: page)
        }
    }
#endif
