import AppCore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

public struct AudioActionView: View {
    private let workspace: AudioWorkspace
    private let action: AudioAction

    public init(workspace: AudioWorkspace, action: AudioAction) {
        self.workspace = workspace
        self.action = action
    }

    public var body: some View {
        AudioActionContent(model: workspace.model(for: action))
    }
}

struct AudioActionContent: View {
    @Bindable var model: AudioToolModel
    @State private var isImporting = false
    @State private var isExportingAudio = false
    @State private var isExportingTranscript = false
    @State private var isTargeted = false
    @State private var previewURL: URL?

    private var isEmpty: Bool { model.source == nil && model.result == nil }

    var body: some View {
        Group {
            if isEmpty {
                emptyState
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(model.action.color)
        .safeAreaBar(edge: .bottom) {
            if !isEmpty { bottomBar.padding(.horizontal).padding(.vertical, 12) }
        }
        .overlay { dropHighlight }
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first(where: AudioWorkspace.isSupported) else { return false }
            model.setSource(first)
            return true
        } isTargeted: {
            isTargeted = $0
        }
        #if os(iOS)
            .navigationTitle(model.action.title)
            .toolbar {
                if model.result != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Start Over", systemImage: "arrow.counterclockwise") {
                            StudioHaptics.selection()
                            model.prepareForNextRun()
                            model.startOver()
                        }
                        .disabled(model.isWorking)
                    }
                }
            }
        #endif
        .studioFileImporter(
            isPresented: $isImporting,
            allowedContentTypes: AudioAction.allowedContentTypes,
            allowsMultipleSelection: false
        ) {
            switch $0 {
            case .success(let urls):
                if let first = urls.first { model.setSource(first) }
            case .failure(let failure):
                model.error = failure.localizedDescription
            }
        }
        .fileExporter(
            isPresented: $isExportingAudio,
            document: AudioCopyDocument(url: model.result?.fileURL),
            contentType: model.action == .convert
                ? model.outputFormat.contentType : (model.action == .transcribe ? .movie : .mpeg4Audio),
            defaultFilename: model.result?.fileURL?.deletingPathExtension().lastPathComponent
        ) {
            if case .failure(let failure) = $0, (failure as? CocoaError)?.code != .userCancelled {
                model.error = "Could not save audio: \(failure.localizedDescription)"
            }
        }
        .fileExporter(
            isPresented: $isExportingTranscript,
            document: TranscriptTextDocument(text: model.renderedTranscript()),
            contentType: model.exportFormat.contentType,
            defaultFilename: model.transcriptExportFilename()
        ) {
            if case .failure(let failure) = $0, (failure as? CocoaError)?.code != .userCancelled {
                model.error = "Could not save transcript: \(failure.localizedDescription)"
            }
        }
        .quickLookPreview($previewURL)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text(model.action.emptyTitle)
            } icon: {
                Image(systemName: model.action.systemImage)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(model.action.color)
            }
        } description: {
            VStack(spacing: 8) {
                Text(model.action.emptyDetail)
                #if os(macOS)
                    Text("You can also drop an audio or video file here.").font(.footnote)
                #endif
            }
        } actions: {
            Button("Choose…") { isImporting = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("o")
            if let error = model.error {
                AudioNoticeBanner(text: error)
            }
        }
    }

    @ViewBuilder private var dropHighlight: some View {
        if isTargeted {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(model.action.color, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(model.action.color.opacity(0.08), in: .rect(cornerRadius: 14))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var content: some View {
        Form {
            if let source = model.source {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: source.info?.hasVideo == true ? "film" : "waveform")
                            .font(.title2)
                            .foregroundStyle(model.action.color)
                            .frame(width: 44, height: 44)
                            .background(model.action.color.opacity(0.12), in: .rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name).font(.headline).lineLimit(2)
                            if let info = source.info {
                                Text(audioDetail(duration: info.durationSeconds, byteSize: info.byteSize))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            } else {
                                Text("Reading…").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Button("Replace…") { isImporting = true }
                            .keyboardShortcut("o")
                            .disabled(model.isWorking)
                    }
                }
            }
            if let error = model.error {
                Section { AudioNoticeBanner(text: error) }
                    .listRowBackground(Color.clear)
                    .listRowInsets(.init())
            }
            switch model.action {
            case .transcribe:
                Section {
                    Picker("Export Format", selection: $model.exportFormat) {
                        ForEach(TranscriptExportFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    .disabled(model.isWorking)
                } header: {
                    Text("Transcription")
                } footer: {
                    Text("Runs completely offline using Apple’s on-device speech recognizer.")
                }

            case .convert:
                Section {
                    Picker("Format", selection: $model.outputFormat) {
                        ForEach(AudioOutputFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    if model.outputFormat.supportsBitRate {
                        Picker("Bit Rate", selection: $model.bitRate) {
                            ForEach(AudioBitRate.allCases) { rate in
                                Text(rate.title).tag(rate)
                            }
                        }
                    }
                    Toggle("Normalize Loudness", isOn: $model.normalizeLoudness)
                } header: {
                    Text("Output")
                } footer: {
                    Text("Creates a separate verified audio file. Your original file is unchanged.")
                }
                .disabled(model.isWorking)

            case .trim:
                Section {
                    Picker("Mode", selection: $model.trimMode) {
                        ForEach(AudioTrimMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(model.trimMode.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if model.trimMode == .range {
                        LabeledContent("Start (seconds)") {
                            TextField("0", value: $model.trimStartSeconds, format: .number)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent("End (seconds)") {
                            TextField("0", value: $model.trimEndSeconds, format: .number)
                                .multilineTextAlignment(.trailing)
                        }
                    } else {
                        let secondsText = model.minimumSilenceSeconds.formatted(.number.precision(.fractionLength(1)))
                        Stepper(
                            "Minimum Silence: \(secondsText) s",
                            value: $model.minimumSilenceSeconds,
                            in: 0.4...3.0,
                            step: 0.2
                        )
                    }
                } header: {
                    Text("Trim Options")
                } footer: {
                    Text("Outputs an M4A copy and keeps your original file untouched.")
                }
                .disabled(model.isWorking)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var bottomBar: some View {
        if model.isWorking {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.statusText.isEmpty ? "Working…" : model.statusText).font(.subheadline)
                    if let progress = model.progressFraction {
                        ProgressView(value: progress, total: 1)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                }
                Button("Cancel", role: .cancel) { model.cancel() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
        } else if let result = model.result {
            AudioResultCard(
                model: model,
                result: result,
                saveAudio: { isExportingAudio = true },
                saveTranscript: { isExportingTranscript = true },
                preview: { if let url = result.fileURL { previewURL = url } }
            )
        } else {
            HStack {
                Spacer()
                Button {
                    model.start()
                } label: {
                    #if os(macOS)
                        Text(model.action.primaryTitle)
                    #else
                        Text(model.action.primaryTitle).frame(maxWidth: .infinity)
                    #endif
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canStart)
                .accessibilityIdentifier("audio.primary")
            }
        }
    }
}

struct AudioResultCard: View {
    @Bindable var model: AudioToolModel
    let result: AudioResult
    var saveAudio: () -> Void
    var saveTranscript: () -> Void
    var preview: () -> Void
    @Environment(\.studioDragSession) private var dragSession
    @State private var didCopy = false

    var body: some View {
        Group {
            if let url = result.fileURL {
                cardContent
                    .onDrag {
                        dragSession?.begin(urls: [url])
                        return DragOut.itemProvider(for: url)
                    } preview: {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(model.action.color)
                            Text(url.lastPathComponent)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .studioGlassSurface(cornerRadius: 12, tint: model.action.color)
                    }
            } else {
                cardContent
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("audio.result")
        .onChange(of: model.exportFormat) { _, _ in
            didCopy = false
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let transcript = result.transcript {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(transcript.wordCount) words transcribed offline")
                            .font(.headline)
                        Text(model.action.resultSentence)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                ScrollView {
                    Text(model.renderedTranscript())
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))

                if let summary = result.summary {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("On-Device Summary", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.purple)
                        Text(summary)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.purple.opacity(0.08), in: .rect(cornerRadius: 8))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Button(
                            "Save \(model.exportFormat.fileExtension.uppercased())…",
                            systemImage: "square.and.arrow.down",
                            action: saveTranscript
                        )
                        .buttonStyle(.borderedProminent)
                        Button(
                            didCopy ? "Copied" : "Copy Text",
                            systemImage: didCopy ? "checkmark" : "doc.on.clipboard"
                        ) {
                            SystemPasteboard().copy(text: model.renderedTranscript())
                            didCopy = true
                        }
                        .buttonStyle(.bordered)
                        if model.canSummarize {
                            Button("Summarize", systemImage: "sparkles") { model.summarizeTranscript() }
                                .buttonStyle(.bordered)
                        } else if model.isSummarizing {
                            ProgressView().controlSize(.small)
                        }
                        if let videoURL = result.fileURL {
                            Button("Save Video…", systemImage: "film", action: saveAudio)
                                .buttonStyle(.bordered)
                            ShareLink(item: videoURL) { Label("Share Video", systemImage: "square.and.arrow.up") }
                                .buttonStyle(.bordered)
                        } else if model.canBurnSubtitles {
                            Button("Burn Captions", systemImage: "captions.bubble") { model.burnSubtitlesIntoVideo() }
                                .buttonStyle(.bordered)
                        }
                        Button("Run Again", systemImage: "arrow.clockwise") { model.prepareForNextRun() }
                            .buttonStyle(.bordered)
                        Button("Start Over", systemImage: "arrow.counterclockwise") { model.startOver() }
                            .buttonStyle(.bordered)
                    }
                }
            } else if let url = result.fileURL {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent).font(.headline).lineLimit(1)
                        Text(audioDetail(duration: result.durationSeconds ?? 0, byteSize: result.byteSize ?? 0))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let before = result.originalDurationSeconds, let after = result.durationSeconds,
                            model.action == .trim, before - after > 0.2
                        {
                            Text("Removed \((before - after).formatted(.number.precision(.fractionLength(1)))) s")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button("Save…", systemImage: "square.and.arrow.down", action: saveAudio)
                                .buttonStyle(.borderedProminent)
                            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                                .buttonStyle(.bordered)
                            Button("Quick Look", systemImage: "eye", action: preview)
                                .buttonStyle(.bordered)
                            Button("Run Again", systemImage: "arrow.clockwise") { model.prepareForNextRun() }
                                .buttonStyle(.bordered)
                            Button("Start Over", systemImage: "arrow.counterclockwise") { model.startOver() }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }
}

struct AudioNoticeBanner: View {
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.red.opacity(0.12), in: .rect(cornerRadius: 12))
    }
}

func audioDetail(duration: Double, byteSize: Int64) -> String {
    let formattedDuration = TranscriptExporter.formatShortTimestamp(duration)
    let formattedSize = byteSize.formatted(.byteCount(style: .file))
    return "\(formattedDuration) · \(formattedSize)"
}

extension AudioOutputFormat {
    var contentType: UTType {
        switch self {
        case .m4aAAC, .m4aALAC: .mpeg4Audio
        case .m4rRingtone: UTType(filenameExtension: "m4r") ?? .mpeg4Audio
        case .wav: .wav
        case .aiff: .aiff
        }
    }
}
