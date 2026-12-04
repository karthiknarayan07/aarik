import AVFoundation
import AppCore
import Assistant
import Foundation
import Testing

@testable import AudioTool

private func makeScratchDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "AudioToolTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// Writes a mono 44.1 kHz 16-bit PCM WAV file composed of `(seconds, amplitude)` segments.
private func makeSyntheticWAV(at url: URL, segments: [(seconds: Double, amplitude: Float)]) throws {
    let sampleRate = 44_100.0
    let format = try #require(
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false))
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    for segment in segments {
        let frameCount = AVAudioFrameCount((segment.seconds * sampleRate).rounded())
        guard frameCount > 0 else { continue }
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let channel = try #require(buffer.floatChannelData?[0])
        for index in 0..<Int(frameCount) {
            if segment.amplitude == 0 {
                channel[index] = 0
            } else {
                let phase = 2.0 * Double.pi * 440.0 * Double(index) / sampleRate
                channel[index] = segment.amplitude * Float(sin(phase))
            }
        }
        try file.write(from: buffer)
    }
}

private struct FakeTranscriber: AudioTranscribing {
    let document: TranscriptDocument

    func transcribe(
        url: URL,
        locale: Locale,
        progress: @escaping @Sendable (String) -> Void
    ) async throws -> TranscriptDocument {
        progress("Transcribing offline…")
        return document
    }
}

struct AudioToolCatalogTests {
    @Test func isOfferedOnBothPlatformsAndAcceptsAudioAndVideo() {
        let tool = AudioTool()
        #expect(ToolRegistry.tools(for: .macOS, from: [tool]).map(\.id) == ["audio"])
        #expect(ToolRegistry.tools(for: .iOS, from: [tool]).map(\.id) == ["audio"])
        #expect(tool.accepts(.file(URL(filePath: "/tmp/memo.M4A"))))
        #expect(tool.accepts(.file(URL(filePath: "/tmp/clip.mov"))))
        #expect(tool.accepts(.file(URL(filePath: "/tmp/song.wav"))))
        #expect(!tool.accepts(.file(URL(filePath: "/tmp/doc.pdf"))))
        #expect(!tool.accepts(.photosAsset(identifier: "x", isVideo: true)))
    }

    @Test func actionsExposeSidebarMetadata() {
        #expect(AudioAction.allCases.map(\.id) == ["transcribe", "convert", "trim"])
        #expect(AudioAction.transcribe.sidebarPage.title == "Transcribe & Subtitles")
        #expect(AudioAction.convert.sidebarPage.title == "Convert Audio")
        #expect(AudioAction.trim.sidebarPage.title == "Trim & Clean")
    }
}

struct TranscriptExporterTests {
    @Test func formatsTextMarkdownSRTAndVTTDeterministically() {
        let doc = TranscriptDocument(segments: [
            TranscriptSegment(startSeconds: 1.25, endSeconds: 4.5, text: "Hello world."),
            TranscriptSegment(startSeconds: 65.0, endSeconds: 68.75, text: "Second line."),
        ])
        #expect(doc.wordCount == 4)
        #expect(TranscriptExporter.render(doc, as: .txt) == "Hello world.\nSecond line.")
        #expect(TranscriptExporter.render(doc, as: .markdown) == "[00:01] Hello world.\n\n[01:05] Second line.")
        #expect(
            TranscriptExporter.render(doc, as: .srt) == """
                1
                00:00:01,250 --> 00:00:04,500
                Hello world.

                2
                00:01:05,000 --> 00:01:08,750
                Second line.
                """)
        #expect(
            TranscriptExporter.render(doc, as: .vtt) == """
                WEBVTT

                00:00:01.250 --> 00:00:04.500
                Hello world.

                00:01:05.000 --> 00:01:08.750
                Second line.
                """)
    }
}

struct AudioConverterTests {
    @Test func convertsWAVToAACLosslessAndAIFFAndRefusesExistingDestination() async throws {
        let dir = try makeScratchDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "tone.wav")
        try makeSyntheticWAV(at: source, segments: [(1.0, 0.4)])

        let m4a = dir.appending(path: "out-aac.m4a")
        try await AudioConverter.convert(
            source: source, output: m4a, options: AudioConvertOptions(format: .m4aAAC, bitRate: .kbps192))
        let m4aInfo = try await AudioFileInspector.inspect(m4a)
        #expect(abs(m4aInfo.durationSeconds - 1.0) < 0.2)
        #expect(m4aInfo.byteSize > 0)

        let alac = dir.appending(path: "out-alac.m4a")
        try await AudioConverter.convert(
            source: source, output: alac, options: AudioConvertOptions(format: .m4aALAC))
        let alacInfo = try await AudioFileInspector.inspect(alac)
        #expect(abs(alacInfo.durationSeconds - 1.0) < 0.2)

        let aiff = dir.appending(path: "out.aiff")
        try await AudioConverter.convert(
            source: m4a, output: aiff, options: AudioConvertOptions(format: .aiff))
        let aiffInfo = try await AudioFileInspector.inspect(aiff)
        #expect(abs(aiffInfo.durationSeconds - 1.0) < 0.2)

        let existingData = Data("keep".utf8)
        let existing = dir.appending(path: "existing.m4a")
        try existingData.write(to: existing)
        await #expect(throws: AudioError.exists) {
            try await AudioConverter.convert(
                source: source, output: existing, options: AudioConvertOptions(format: .m4aAAC))
        }
        #expect(try Data(contentsOf: existing) == existingData)
    }
}

struct AudioTrimmerTests {
    @Test func trimsTimeRangeAndRefusesInvalidBounds() async throws {
        let dir = try makeScratchDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "three.wav")
        try makeSyntheticWAV(at: source, segments: [(3.0, 0.3)])
        let output = dir.appending(path: "trimmed.m4a")

        let outcome = try await AudioTrimmer.trim(
            source: source,
            output: output,
            options: AudioTrimOptions(mode: .range, startSeconds: 0.5, endSeconds: 2.0)
        )
        #expect(abs(outcome.outputDuration - 1.5) < 0.25)
        let info = try await AudioFileInspector.inspect(output)
        #expect(abs(info.durationSeconds - 1.5) < 0.25)

        let badOut = dir.appending(path: "bad.m4a")
        await #expect(throws: AudioError.invalidRange) {
            try await AudioTrimmer.trim(
                source: source, output: badOut,
                options: AudioTrimOptions(mode: .range, startSeconds: 2.0, endSeconds: 1.0))
        }
        #expect(!FileManager.default.fileExists(atPath: badOut.path))
    }

    @Test func removesLongSilenceGapsWhilePreservingActiveAudio() async throws {
        let dir = try makeScratchDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "paused.wav")
        try makeSyntheticWAV(
            at: source,
            segments: [
                (1.5, 0.0),
                (1.0, 0.4),
                (1.6, 0.0),
                (1.0, 0.4),
            ])
        let output = dir.appending(path: "cleaned.m4a")
        let outcome = try await AudioTrimmer.trim(
            source: source,
            output: output,
            options: AudioTrimOptions(mode: .removeSilence, minimumSilenceSeconds: 0.8)
        )
        #expect(outcome.originalDuration > 4.9)
        #expect(outcome.outputDuration < 3.2)
        #expect(outcome.secondsRemoved > 1.8)

        let silent = dir.appending(path: "silent.wav")
        try makeSyntheticWAV(at: silent, segments: [(1.5, 0.0)])
        let silentOut = dir.appending(path: "silent-out.m4a")
        await #expect(throws: AudioError.noSpeechDetected) {
            try await AudioTrimmer.trim(
                source: silent, output: silentOut,
                options: AudioTrimOptions(mode: .removeSilence, minimumSilenceSeconds: 0.6))
        }
        #expect(!FileManager.default.fileExists(atPath: silentOut.path))
    }
}

struct AudioTemporaryStoreTests {
    @Test func sweepRemovesOnlyOwnedDirectoriesAndIgnoresOthers() throws {
        let root = try makeScratchDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AudioTemporaryStore(root: root)

        let owned = try store.makeOutput(named: "Demo (AAC).m4a")
        try Data("audio".utf8).write(to: owned)

        let foreignDir = root.appending(path: "foreign", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: foreignDir, withIntermediateDirectories: true)
        let foreignFile = foreignDir.appending(path: "keep.txt")
        try Data("keep".utf8).write(to: foreignFile)

        store.sweep()
        #expect(!FileManager.default.fileExists(atPath: owned.path))
        #expect(FileManager.default.fileExists(atPath: foreignFile.path))
    }
}

@MainActor
struct AudioWorkspaceTests {
    private func settle(_ model: AudioToolModel) async {
        for _ in 0..<400 where model.isReading || model.isWorking || model.isSummarizing {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    @Test func transcribeAndSummarizePopulateTranscriptAndCleanUpOnStartOver() async throws {
        let dir = try makeScratchDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Voice Memo.wav")
        try makeSyntheticWAV(at: source, segments: [(1.0, 0.35)])

        let fakeDoc = TranscriptDocument(segments: [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 1.0, text: "Ship release tomorrow.")
        ])
        let fakeClient = ScriptedChatClient(isAvailable: true, reason: .notEnabled) { _ in
            [.text("- Ship release tomorrow.")]
        }
        let store = AudioTemporaryStore(root: dir.appending(path: "work"))
        let workspace = AudioWorkspace(
            store: store, transcriber: FakeTranscriber(document: fakeDoc), assistantClient: fakeClient)

        let model = workspace.model(for: .transcribe)
        model.setSource(source)
        await settle(model)
        #expect(model.canStart)

        model.start()
        await settle(model)
        #expect(model.result?.transcript?.plainText == "Ship release tomorrow.")
        #expect(model.canSummarize)

        model.summarizeTranscript()
        await settle(model)
        #expect(model.result?.summary == "- Ship release tomorrow.")
        #expect(!model.canSummarize)

        model.startOver()
        #expect(model.source == nil && model.result == nil)
    }

    @Test func convertModelProducesVerifiedFileAndDiscardsOnStartOver() async throws {
        let dir = try makeScratchDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Clip.wav")
        try makeSyntheticWAV(at: source, segments: [(1.0, 0.35)])

        let store = AudioTemporaryStore(root: dir.appending(path: "work"))
        let workspace = AudioWorkspace(store: store)
        let model = workspace.model(for: .convert)
        model.setSource(source)
        await settle(model)
        model.outputFormat = .m4aAAC
        model.start()
        await settle(model)

        let outputURL = try #require(model.result?.fileURL)
        #expect(FileManager.default.fileExists(atPath: outputURL.path))
        model.startOver()
        #expect(!FileManager.default.fileExists(atPath: outputURL.path))
    }

    @Test func ringtoneExportAndLoudnessNormalizationProduceVerifiedOutput() async throws {
        let dir = try makeScratchDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = dir.appending(path: "Quiet.wav")
        try makeSyntheticWAV(at: source, segments: [(1.0, 0.05)])

        let out = dir.appending(path: "Ringtone.m4r")
        try await AudioConverter.convert(
            source: source,
            output: out,
            options: AudioConvertOptions(format: .m4rRingtone, bitRate: .kbps192, normalizeLoudness: true))

        #expect(FileManager.default.fileExists(atPath: out.path))
        let info = try await AudioFileInspector.inspect(out)
        #expect(info.byteSize > 0)
        #expect(abs(info.durationSeconds - 1.0) < 0.25)
    }
}
