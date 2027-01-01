import AppCore
import Assistant
import Foundation
import Observation

struct AudioSourceItem: Equatable {
    let url: URL
    var info: AudioFileInfo?
    var name: String { url.lastPathComponent }
}

struct AudioResult: Equatable {
    let fileURL: URL?
    let byteSize: Int64?
    let originalByteSize: Int64?
    let durationSeconds: Double?
    let originalDurationSeconds: Double?
    let transcript: TranscriptDocument?
    var summary: String?
}

@MainActor
@Observable
public final class AudioWorkspace {
    @ObservationIgnored private let store: AudioTemporaryStore
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let transcriber: any AudioTranscribing
    @ObservationIgnored private let assistantClient: (any LanguageModelClient)?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var models: [AudioAction: AudioToolModel] = [:]

    public init(
        relaunchGate: RelaunchGate? = nil,
        transcriber: any AudioTranscribing = SystemAudioTranscriber(),
        assistantClient: (any LanguageModelClient)? = nil,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.store = AudioTemporaryStore()
        self.relaunchGate = relaunchGate
        self.transcriber = transcriber
        self.assistantClient = assistantClient
        self.recentOutputs = recentOutputs
        self.store.sweep()
        build()
    }

    init(
        store: AudioTemporaryStore,
        relaunchGate: RelaunchGate? = nil,
        transcriber: any AudioTranscribing = SystemAudioTranscriber(),
        assistantClient: (any LanguageModelClient)? = nil,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.store = store
        self.relaunchGate = relaunchGate
        self.transcriber = transcriber
        self.assistantClient = assistantClient
        self.recentOutputs = recentOutputs
        self.store.sweep()
        build()
    }

    private func build() {
        for action in AudioAction.allCases {
            models[action] = AudioToolModel(
                action: action, store: store, relaunchGate: relaunchGate,
                transcriber: transcriber, assistantClient: assistantClient,
                recentOutputs: recentOutputs)
        }
    }

    public var hasWork: Bool {
        models.values.contains { $0.isWorking || $0.isSummarizing }
    }

    func model(for action: AudioAction) -> AudioToolModel {
        guard let model = models[action] else { preconditionFailure("No model for \(action)") }
        return model
    }

    public func receive(urls: [URL], action: AudioAction = .transcribe) {
        let model = model(for: action)
        guard !model.isWorking, let first = urls.first(where: Self.isSupported) else { return }
        if model.result != nil {
            model.prepareForNextRun()
        }
        model.setSource(first)
    }

    /// Resets transient UI state for a specific audio action when navigating back on iOS.
    public func reset(page: String?) {
        guard let page, let action = AudioAction(rawValue: page) else { return }
        models[action]?.resetForReentry()
    }

    public func cancelAllAndWait() async {
        for model in models.values {
            await model.cancelAndWait()
            model.discardResult()
        }
    }

    static func isSupported(_ url: URL) -> Bool {
        AudioTool.supportedExtensions.contains(url.pathExtension.lowercased())
    }
}

@MainActor
@Observable
final class AudioToolModel {
    let action: AudioAction
    private(set) var source: AudioSourceItem?
    private(set) var isReading = false
    private(set) var isWorking = false
    private(set) var isSummarizing = false
    private(set) var statusText = ""
    private(set) var progressFraction: Double?
    private(set) var result: AudioResult?
    var error: String?

    var outputFormat: AudioOutputFormat = .m4aAAC
    var bitRate: AudioBitRate = .kbps192
    var normalizeLoudness = false
    var trimMode: AudioTrimMode = .removeSilence
    var trimStartSeconds: Double = 0
    var trimEndSeconds: Double = 0
    var minimumSilenceSeconds: Double = 0.8
    var exportFormat: TranscriptExportFormat = .txt

    @ObservationIgnored private let store: AudioTemporaryStore
    @ObservationIgnored private let relaunchGate: RelaunchGate?
    @ObservationIgnored private let transcriber: any AudioTranscribing
    @ObservationIgnored private let assistantClient: (any LanguageModelClient)?
    @ObservationIgnored private let recentOutputs: RecentOutputsStore?
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var stagedSourceCopy: URL?

    init(
        action: AudioAction,
        store: AudioTemporaryStore,
        relaunchGate: RelaunchGate?,
        transcriber: any AudioTranscribing,
        assistantClient: (any LanguageModelClient)?,
        recentOutputs: RecentOutputsStore? = nil
    ) {
        self.action = action
        self.store = store
        self.relaunchGate = relaunchGate
        self.transcriber = transcriber
        self.assistantClient = assistantClient
        self.recentOutputs = recentOutputs
    }

    var canStart: Bool {
        guard !isWorking, !isReading, result == nil, let info = source?.info, info.hasAudio else { return false }
        if action == .trim, trimMode == .range {
            return trimStartSeconds >= 0 && trimEndSeconds > trimStartSeconds
                && trimEndSeconds <= info.durationSeconds + 0.05
        }
        return true
    }

    var canSummarize: Bool {
        guard action == .transcribe, !isSummarizing, let result, let transcript = result.transcript, !transcript.isEmpty
        else { return false }
        return assistantClient?.isAvailable == true && result.summary == nil
    }

    func setSource(_ url: URL) {
        guard !isWorking else { return }
        if result != nil {
            prepareForNextRun()
        }
        readTask?.cancel()
        cleanupStagedSource()
        error = nil
        source = AudioSourceItem(url: url, info: nil)
        isReading = true
        readTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                () -> Result<(AudioFileInfo, URL?), any Error> in
                do {
                    let info = try await AudioFileInspector.inspect(url)
                    return .success((info, nil))
                } catch {
                    return .failure(error)
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            isReading = false
            switch outcome {
            case .success(let (info, _)):
                source?.info = info
                trimStartSeconds = 0
                trimEndSeconds = (info.durationSeconds * 10).rounded() / 10
            case .failure(let failure):
                source = nil
                error = failure.localizedDescription
            }
        }
    }

    func start() {
        guard canStart, let source, let info = source.info else { return }
        error = nil
        isWorking = true
        statusText = action == .transcribe ? "Starting…" : "Working…"
        progressFraction = action == .transcribe ? nil : 0

        let gate = relaunchGate
        let gateToken = gate?.beginIndependentWork()

        let store = store
        let transcriber = transcriber
        let action = action
        let sourceURL = source.url
        let format = outputFormat
        let rate = bitRate
        let normalize = normalizeLoudness
        let trimOptions = AudioTrimOptions(
            mode: trimMode,
            startSeconds: trimStartSeconds,
            endSeconds: trimEndSeconds,
            minimumSilenceSeconds: minimumSilenceSeconds
        )

        workTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> AudioResult in
                let stagedInput = try store.makeStagingFile(
                    extension: sourceURL.pathExtension.isEmpty ? "m4a" : sourceURL.pathExtension)
                try? FileManager.default.removeItem(at: stagedInput)
                try AudioFileInspector.coordinatedCopy(from: sourceURL, to: stagedInput)
                defer { store.discard(stagedInput) }

                switch action {
                case .transcribe:
                    let transcript = try await transcriber.transcribe(url: stagedInput, locale: .current) {
                        [weak self] message in
                        Task { @MainActor in self?.statusText = message }
                    }
                    return AudioResult(
                        fileURL: nil,
                        byteSize: nil,
                        originalByteSize: info.byteSize,
                        durationSeconds: info.durationSeconds,
                        originalDurationSeconds: info.durationSeconds,
                        transcript: transcript,
                        summary: nil
                    )

                case .convert:
                    let outputName = AudioOutputName.make(
                        source: sourceURL, suffix: format.summarySuffix, pathExtension: format.pathExtension)
                    let destination = try store.makeOutput(named: outputName)
                    do {
                        try await AudioConverter.convert(
                            source: stagedInput, output: destination,
                            options: AudioConvertOptions(
                                format: format, bitRate: rate, normalizeLoudness: normalize)
                        ) { fraction in
                            Task { @MainActor in self?.progressFraction = fraction }
                        }
                        let outInfo = try await AudioFileInspector.inspect(destination)
                        return AudioResult(
                            fileURL: destination,
                            byteSize: outInfo.byteSize,
                            originalByteSize: info.byteSize,
                            durationSeconds: outInfo.durationSeconds,
                            originalDurationSeconds: info.durationSeconds,
                            transcript: nil,
                            summary: nil
                        )
                    } catch {
                        store.discard(destination)
                        throw error
                    }

                case .trim:
                    let suffix = trimOptions.mode == .removeSilence ? "Cleaned" : "Trimmed"
                    let outputName = AudioOutputName.make(source: sourceURL, suffix: suffix, pathExtension: "m4a")
                    let destination = try store.makeOutput(named: outputName)
                    do {
                        let outcome = try await AudioTrimmer.trim(
                            source: stagedInput, output: destination, options: trimOptions
                        ) { fraction in
                            Task { @MainActor in self?.progressFraction = fraction }
                        }
                        let outInfo = try await AudioFileInspector.inspect(destination)
                        return AudioResult(
                            fileURL: destination,
                            byteSize: outInfo.byteSize,
                            originalByteSize: info.byteSize,
                            durationSeconds: outcome.outputDuration,
                            originalDurationSeconds: outcome.originalDuration,
                            transcript: nil,
                            summary: nil
                        )
                    } catch {
                        store.discard(destination)
                        throw error
                    }
                }
            }

            do {
                let finished = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard let self else {
                    if let url = finished.fileURL { store.discard(url) }
                    if let gateToken { gate?.endIndependentWork(gateToken) }
                    return
                }
                result = finished
                statusText = ""
                progressFraction = nil
                isWorking = false
                workTask = nil
                if let fileURL = finished.fileURL {
                    recentOutputs?.record(
                        toolID: AudioTool().id,
                        actionTitle: action.title,
                        outputs: [fileURL],
                        inputCount: 1
                    )
                }
                if let gateToken { gate?.endIndependentWork(gateToken) }
            } catch {
                guard let self else {
                    if let gateToken { gate?.endIndependentWork(gateToken) }
                    return
                }
                if !(error is CancellationError) {
                    self.error = error.localizedDescription
                } else {
                    self.error = "Cancelled."
                }
                statusText = ""
                progressFraction = nil
                isWorking = false
                workTask = nil
                if let gateToken { gate?.endIndependentWork(gateToken) }
            }
        }
    }

    var canBurnSubtitles: Bool {
        action == .transcribe && source?.info?.hasVideo == true && result?.transcript != nil && !isWorking
    }

    func burnSubtitlesIntoVideo() {
        guard canBurnSubtitles, let sourceURL = source?.url, let transcript = result?.transcript else { return }
        error = nil
        isWorking = true
        statusText = "Burning subtitles into video…"
        progressFraction = nil
        let store = self.store
        let ext = sourceURL.pathExtension.lowercased() == "mp4" ? "mp4" : "mov"
        let outName = AudioOutputName.make(source: sourceURL, suffix: "Captioned", pathExtension: ext)

        workTask = Task { [weak self] in
            do {
                let destination = try store.makeOutput(named: outName)
                do {
                    try await AudioSubtitleMuxer.burnSubtitles(
                        videoURL: sourceURL, transcript: transcript, output: destination
                    ) { fraction in
                        Task { @MainActor in self?.progressFraction = fraction }
                    }
                    let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    await MainActor.run {
                        guard let self else {
                            store.discard(destination)
                            return
                        }
                        self.result = AudioResult(
                            fileURL: destination,
                            byteSize: size,
                            originalByteSize: self.result?.originalByteSize,
                            durationSeconds: self.result?.durationSeconds,
                            originalDurationSeconds: self.result?.originalDurationSeconds,
                            transcript: transcript,
                            summary: self.result?.summary
                        )
                        self.recentOutputs?.record(
                            toolID: AudioTool().id,
                            actionTitle: "Burn Captions",
                            outputs: [destination],
                            inputCount: 1
                        )
                        self.statusText = ""
                        self.progressFraction = nil
                        self.isWorking = false
                        self.workTask = nil
                    }
                } catch {
                    store.discard(destination)
                    throw error
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.error = error is CancellationError ? "Cancelled." : error.localizedDescription
                    self.statusText = ""
                    self.progressFraction = nil
                    self.isWorking = false
                    self.workTask = nil
                }
            }
        }
    }

    func summarizeTranscript() {
        guard canSummarize, let client = assistantClient, let transcript = result?.transcript else { return }
        isSummarizing = true
        error = nil
        summaryTask = Task { [weak self] in
            do {
                let summary = try await TranscriptSummarizer.summarize(transcript, using: client)
                guard !Task.isCancelled, let self else { return }
                result?.summary = summary
                isSummarizing = false
                summaryTask = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.error = "Could not summarize transcript."
                isSummarizing = false
                summaryTask = nil
            }
        }
    }

    func cancel() {
        workTask?.cancel()
        summaryTask?.cancel()
    }

    func cancelAndWait() async {
        readTask?.cancel()
        workTask?.cancel()
        summaryTask?.cancel()
        await workTask?.value
        await summaryTask?.value
    }

    func discardResult() {
        if let url = result?.fileURL, recentOutputs?.contains(url: url) != true {
            store.discard(url)
        }
        result = nil
    }

    func startOver() {
        guard !isWorking, !isSummarizing else { return }
        readTask?.cancel()
        isReading = false
        discardResult()
        cleanupStagedSource()
        source = nil
        error = nil
        statusText = ""
        progressFraction = nil
    }

    func prepareForNextRun() {
        guard !isWorking, !isSummarizing, let old = result else { return }
        if let url = old.fileURL, recentOutputs?.contains(url: url) != true {
            store.discard(url)
        }
        result = nil
        error = nil
        statusText = ""
        progressFraction = nil
    }

    func resetForReentry() {
        readTask?.cancel()
        readTask = nil
        workTask?.cancel()
        workTask = nil
        summaryTask?.cancel()
        summaryTask = nil
        isReading = false
        isWorking = false
        isSummarizing = false
        if let url = result?.fileURL, recentOutputs?.contains(url: url) != true {
            store.discard(url)
        }
        result = nil
        cleanupStagedSource()
        source = nil
        error = nil
        statusText = ""
        progressFraction = nil
    }

    private func cleanupStagedSource() {
        if let stagedSourceCopy {
            store.discard(stagedSourceCopy)
            self.stagedSourceCopy = nil
        }
    }

    func renderedTranscript() -> String {
        guard let transcript = result?.transcript else { return "" }
        return TranscriptExporter.render(transcript, as: exportFormat)
    }

    func transcriptExportFilename() -> String {
        let stem = source.map { AudioOutputName.stem(of: $0.url) } ?? "Transcript"
        return stem
    }
}
