@preconcurrency import AVFoundation
import CoreMedia
import Darwin
import Foundation

public enum AudioOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case m4aAAC
    case m4aALAC
    case wav
    case aiff

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .m4aAAC: "M4A (AAC)"
        case .m4aALAC: "Apple Lossless (M4A)"
        case .wav: "WAV (PCM)"
        case .aiff: "AIFF (PCM)"
        }
    }

    public var pathExtension: String {
        switch self {
        case .m4aAAC, .m4aALAC: "m4a"
        case .wav: "wav"
        case .aiff: "aiff"
        }
    }

    var fileType: AVFileType {
        switch self {
        case .m4aAAC, .m4aALAC: .m4a
        case .wav: .wav
        case .aiff: .aiff
        }
    }

    public var supportsBitRate: Bool {
        self == .m4aAAC
    }

    public var summarySuffix: String {
        switch self {
        case .m4aAAC: "AAC"
        case .m4aALAC: "Lossless"
        case .wav: "WAV"
        case .aiff: "AIFF"
        }
    }
}

public enum AudioBitRate: Int, CaseIterable, Identifiable, Sendable {
    case kbps128 = 128_000
    case kbps192 = 192_000
    case kbps256 = 256_000

    public var id: Int { rawValue }

    public var title: String {
        "\(rawValue / 1000) kbps"
    }
}

public struct AudioConvertOptions: Equatable, Sendable {
    public var format: AudioOutputFormat
    public var bitRate: AudioBitRate

    public init(format: AudioOutputFormat = .m4aAAC, bitRate: AudioBitRate = .kbps192) {
        self.format = format
        self.bitRate = bitRate
    }
}

public enum AudioConverter {
    public static func convert(
        source: URL,
        output: URL,
        options: AudioConvertOptions,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw AudioError.exists }

        let asset = AVURLAsset(url: source)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let sourceTrack = audioTracks.first else { throw AudioError.noAudio }
        let sourceDuration = try await asset.load(.duration).seconds
        guard sourceDuration.isFinite, sourceDuration > 0 else { throw AudioError.invalidInput }

        let descriptions = try await sourceTrack.load(.formatDescriptions)
        let asbd = descriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let sampleRate = (asbd?.mSampleRate ?? 44_100) > 0 ? (asbd?.mSampleRate ?? 44_100) : 44_100
        let channels = max(1, min(Int(asbd?.mChannelsPerFrame ?? 2), 2))

        let reader = try AVAssetReader(asset: asset)
        let readerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: sourceTrack, outputSettings: readerSettings)
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { throw AudioError.invalidInput }
        reader.add(readerOutput)

        let partial = output.deletingLastPathComponent().appending(
            path: ".\(UUID().uuidString).partial.\(options.format.pathExtension)")
        defer { try? FileManager.default.removeItem(at: partial) }

        let writer = try AVAssetWriter(outputURL: partial, fileType: options.format.fileType)
        if options.format == .m4aAAC || options.format == .m4aALAC {
            writer.metadata = (try? await asset.load(.metadata)) ?? []
        }

        let writerSettings = Self.writerSettings(for: options, sampleRate: sampleRate, channels: channels)
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: writerSettings)
        writerInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerInput) else { throw AudioError.write }
        writer.add(writerInput)

        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error ?? AudioError.write
        }
        writer.startSession(atSourceTime: .zero)

        progress(0)
        try await pumpSamples(
            reader: reader,
            readerOutput: readerOutput,
            writerInput: writerInput,
            totalDuration: sourceDuration,
            progress: progress
        )

        try Task.checkCancellation()
        await writer.finishWriting()
        if writer.status == .failed || reader.status == .failed {
            throw writer.error ?? reader.error ?? AudioError.write
        }

        try await verify(output: partial, expectedDuration: sourceDuration)
        try Task.checkCancellation()

        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? AudioError.exists : AudioError.write
        }
        progress(1)
    }

    private static func writerSettings(
        for options: AudioConvertOptions, sampleRate: Double, channels: Int
    ) -> [String: Any] {
        switch options.format {
        case .m4aAAC:
            return [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: options.bitRate.rawValue,
            ]
        case .m4aALAC:
            return [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitDepthHintKey: 16,
            ]
        case .wav:
            return [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
        case .aiff:
            return [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: true,
                AVLinearPCMIsNonInterleaved: false,
            ]
        }
    }

    private struct PumpState: @unchecked Sendable {
        let reader: AVAssetReader
        let readerOutput: AVAssetReaderTrackOutput
        let writerInput: AVAssetWriterInput
    }

    private static func pumpSamples(
        reader: AVAssetReader,
        readerOutput: AVAssetReaderTrackOutput,
        writerInput: AVAssetWriterInput,
        totalDuration: Double,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let state = PumpState(reader: reader, readerOutput: readerOutput, writerInput: writerInput)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let queue = DispatchQueue(label: "AudioConverter.pump")
            nonisolated(unsafe) var finished = false
            state.writerInput.requestMediaDataWhenReady(on: queue) {
                while state.writerInput.isReadyForMoreMediaData {
                    if Task.isCancelled {
                        state.reader.cancelReading()
                        state.writerInput.markAsFinished()
                        if !finished {
                            finished = true
                            continuation.resume(throwing: CancellationError())
                        }
                        return
                    }
                    if let sampleBuffer = state.readerOutput.copyNextSampleBuffer() {
                        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                        if timestamp.isFinite, totalDuration > 0 {
                            progress(min(max(timestamp / totalDuration, 0), 0.99))
                        }
                        if !state.writerInput.append(sampleBuffer) {
                            state.reader.cancelReading()
                            state.writerInput.markAsFinished()
                            if !finished {
                                finished = true
                                continuation.resume(throwing: AudioError.write)
                            }
                            return
                        }
                    } else {
                        state.writerInput.markAsFinished()
                        if !finished {
                            finished = true
                            if state.reader.status == .failed {
                                continuation.resume(throwing: state.reader.error ?? AudioError.write)
                            } else {
                                continuation.resume()
                            }
                        }
                        return
                    }
                }
            }
        }
    }

    private static func verify(output: URL, expectedDuration: Double) async throws {
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw AudioError.verification("missing audio track") }
        let actualDuration = try await asset.load(.duration).seconds
        guard actualDuration.isFinite, abs(actualDuration - expectedDuration) < 0.25 else {
            throw AudioError.verification("duration mismatch")
        }
        let size = Int64((try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard size > 0 else { throw AudioError.verification("empty output") }
    }
}
