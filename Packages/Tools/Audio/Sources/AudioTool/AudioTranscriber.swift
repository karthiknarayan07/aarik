@preconcurrency import AVFoundation
import Assistant
import CoreMedia
import Foundation
import Speech

public protocol AudioTranscribing: Sendable {
    func transcribe(
        url: URL,
        locale: Locale,
        progress: @escaping @Sendable (String) -> Void
    ) async throws -> TranscriptDocument
}

public struct SystemAudioTranscriber: AudioTranscribing {
    public init() {}

    public func transcribe(
        url: URL,
        locale: Locale,
        progress: @escaping @Sendable (String) -> Void
    ) async throws -> TranscriptDocument {
        try Task.checkCancellation()
        guard SpeechTranscriber.isAvailable else {
            throw AudioError.speechUnavailable
        }
        guard let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw AudioError.unsupportedLocale
        }

        let transcriber = SpeechTranscriber(
            locale: supportedLocale,
            preset: .timeIndexedTranscriptionWithAlternatives
        )

        let status = await AssetInventory.status(forModules: [transcriber])
        switch status {
        case .unsupported:
            throw AudioError.speechUnavailable
        case .supported, .downloading:
            progress("Preparing on-device speech model…")
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
        case .installed:
            break
        @unknown default:
            break
        }

        try Task.checkCancellation()
        progress("Preparing audio…")

        let store = AudioTemporaryStore()
        var stagedAudioURL: URL?
        defer {
            if let stagedAudioURL { store.discard(stagedAudioURL) }
        }

        let inputURL: URL
        if Self.isDirectlyReadableAudio(url) {
            inputURL = url
        } else {
            let tempM4A = try store.makeStagingFile(extension: "m4a")
            stagedAudioURL = tempM4A
            try await Self.extractM4A(from: url, to: tempM4A)
            inputURL = tempM4A
        }

        try Task.checkCancellation()
        progress("Transcribing offline…")

        let audioFile = try AVAudioFile(forReading: inputURL)
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        let collectTask = Task { () -> [TranscriptSegment] in
            var results: [TranscriptSegment] = []
            for try await item in transcriber.results {
                try Task.checkCancellation()
                guard item.isFinal else { continue }
                let text = String(item.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let start = item.range.start.seconds.isFinite ? item.range.start.seconds : 0
                let end = item.range.end.seconds.isFinite ? item.range.end.seconds : start
                results.append(TranscriptSegment(startSeconds: start, endSeconds: end, text: text))
            }
            return results
        }

        do {
            try await analyzer.start(inputAudioFile: audioFile, finishAfterFile: true)
            let segments = try await collectTask.value
            let document = TranscriptDocument(segments: segments, localeIdentifier: supportedLocale.identifier)
            guard !document.isEmpty else {
                throw AudioError.emptyTranscript
            }
            return document
        } catch {
            collectTask.cancel()
            throw error
        }
    }

    private static func isDirectlyReadableAudio(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["m4a", "wav", "aiff", "aif", "caf"].contains(ext) && (try? AVAudioFile(forReading: url)) != nil
    }

    private static func extractM4A(from source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { throw AudioError.noAudio }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw AudioError.invalidInput
        }
        try await export.export(to: destination, as: .m4a)
    }
}

public enum TranscriptSummarizer {
    public static func summarize(
        _ document: TranscriptDocument,
        using client: any LanguageModelClient
    ) async throws -> String {
        guard !document.isEmpty else { throw AudioError.emptyTranscript }
        let clipped = String(document.plainText.prefix(12_000))
        let instructions = """
            Summarize the following offline audio transcript concisely in plain bullet points.
            Include key topics and any clear action items or decisions. Do not invent facts outside the transcript.
            """
        return try await client.respond(to: clipped, instructions: instructions)
    }
}
