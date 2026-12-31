import AVFoundation
import CoreMedia
import Darwin
import Foundation
import os

public enum AudioOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case m4aAAC
    case m4aALAC
    case m4rRingtone
    case wav
    case aiff

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .m4aAAC: "M4A (AAC)"
        case .m4aALAC: "Apple Lossless (M4A)"
        case .m4rRingtone: "iPhone Ringtone (M4R)"
        case .wav: "WAV (PCM)"
        case .aiff: "AIFF (PCM)"
        }
    }

    public var pathExtension: String {
        switch self {
        case .m4aAAC, .m4aALAC: "m4a"
        case .m4rRingtone: "m4r"
        case .wav: "wav"
        case .aiff: "aiff"
        }
    }

    var fileType: AVFileType {
        switch self {
        case .m4aAAC, .m4aALAC, .m4rRingtone: .m4a
        case .wav: .wav
        case .aiff: .aiff
        }
    }

    public var supportsBitRate: Bool {
        self == .m4aAAC || self == .m4rRingtone
    }

    public var summarySuffix: String {
        switch self {
        case .m4aAAC: "AAC"
        case .m4aALAC: "Lossless"
        case .m4rRingtone: "Ringtone"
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
    public var normalizeLoudness: Bool

    public init(
        format: AudioOutputFormat = .m4aAAC,
        bitRate: AudioBitRate = .kbps192,
        normalizeLoudness: Bool = false
    ) {
        self.format = format
        self.bitRate = bitRate
        self.normalizeLoudness = normalizeLoudness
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
        let targetDuration = options.format == .m4rRingtone ? min(sourceDuration, 40.0) : sourceDuration

        let descriptions = try await sourceTrack.load(.formatDescriptions)
        let asbd = descriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let sampleRate = (asbd?.mSampleRate ?? 44_100) > 0 ? (asbd?.mSampleRate ?? 44_100) : 44_100
        let channels = max(1, min(Int(asbd?.mChannelsPerFrame ?? 2), 2))

        let readerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]

        var normalizationGain = 1.0
        if options.normalizeLoudness {
            normalizationGain = try measureNormalizationGain(
                asset: asset, track: sourceTrack, readerSettings: readerSettings, durationLimit: targetDuration)
        }

        let reader = try AVAssetReader(asset: asset)
        if options.format == .m4rRingtone, sourceDuration > 40.0 {
            reader.timeRange = CMTimeRange(
                start: .zero, duration: CMTime(seconds: targetDuration, preferredTimescale: 600))
        }
        let readerOutput = AVAssetReaderTrackOutput(track: sourceTrack, outputSettings: readerSettings)
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { throw AudioError.invalidInput }
        reader.add(readerOutput)

        let partialExt = options.format == .m4rRingtone ? "m4a" : options.format.pathExtension
        let partial = output.deletingLastPathComponent().appending(
            path: ".\(UUID().uuidString).partial.\(partialExt)")
        defer { try? FileManager.default.removeItem(at: partial) }

        let writer = try AVAssetWriter(outputURL: partial, fileType: options.format.fileType)
        if options.format == .m4aAAC || options.format == .m4aALAC || options.format == .m4rRingtone {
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
            totalDuration: targetDuration,
            gain: normalizationGain,
            progress: progress
        )

        try Task.checkCancellation()
        await writer.finishWriting()
        if writer.status == .failed || reader.status == .failed {
            throw writer.error ?? reader.error ?? AudioError.write
        }

        try await verify(output: partial, expectedDuration: targetDuration)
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
        case .m4aAAC, .m4rRingtone:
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

    private static func measureNormalizationGain(
        asset: AVURLAsset,
        track: AVAssetTrack,
        readerSettings: [String: Any],
        durationLimit: Double
    ) throws -> Double {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: durationLimit, preferredTimescale: 600))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: readerSettings)
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return 1.0 }
        reader.add(out)
        guard reader.startReading() else { return 1.0 }

        var maxSample: Int32 = 0
        while let sample = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard
                CMBlockBufferGetDataPointer(
                    block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr)
                    == kCMBlockBufferNoErr,
                let ptr
            else { continue }
            let count = length / MemoryLayout<Int16>.size
            ptr.withMemoryRebound(to: Int16.self, capacity: count) { samples in
                for i in 0..<count {
                    let absVal = abs(Int32(samples[i]))
                    if absVal > maxSample { maxSample = absVal }
                }
            }
        }
        guard maxSample > 0 else { return 1.0 }
        let peakFraction = Double(maxSample) / 32767.0
        let targetPeak = 0.89
        let gain = targetPeak / peakFraction
        return gain > 1.05 ? min(gain, 6.0) : 1.0
    }

    private static func scaledSampleBuffer(_ sample: CMSampleBuffer, gain: Double) -> CMSampleBuffer {
        guard gain > 1.05,
            let block = CMSampleBufferGetDataBuffer(sample),
            let formatDesc = CMSampleBufferGetFormatDescription(sample)
        else { return sample }

        var length = 0
        var srcPtr: UnsafeMutablePointer<Int8>?
        guard
            CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &srcPtr)
                == kCMBlockBufferNoErr,
            let srcPtr, length > 0
        else { return sample }

        var scaledData = Data(count: length)
        let count = length / MemoryLayout<Int16>.size
        scaledData.withUnsafeMutableBytes { dstRaw in
            guard let dst = dstRaw.bindMemory(to: Int16.self).baseAddress else { return }
            srcPtr.withMemoryRebound(to: Int16.self, capacity: count) { src in
                for i in 0..<count {
                    let scaled = (Double(src[i]) * gain).rounded()
                    dst[i] = Int16(min(max(scaled, -32768.0), 32767.0))
                }
            }
        }

        var outBlock: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: length,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: length,
            flags: 0,
            blockBufferOut: &outBlock
        )
        guard createStatus == kCMBlockBufferNoErr, let outBlock else { return sample }
        let copyStatus = scaledData.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(
                with: raw.baseAddress!, blockBuffer: outBlock, offsetIntoDestination: 0, dataLength: length)
        }
        guard copyStatus == kCMBlockBufferNoErr else { return sample }

        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return sample }
        let numSamples = CMSampleBufferGetNumSamples(sample)
        var outSample: CMSampleBuffer?
        guard
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: kCFAllocatorDefault,
                dataBuffer: outBlock,
                formatDescription: formatDesc,
                sampleCount: numSamples,
                presentationTimeStamp: timing.presentationTimeStamp,
                packetDescriptions: nil,
                sampleBufferOut: &outSample
            ) == noErr, let outSample
        else { return sample }
        return outSample
    }

    private struct PumpState: @unchecked Sendable {
        let reader: AVAssetReader
        let readerOutput: AVAssetReaderTrackOutput
        let writerInput: AVAssetWriterInput
    }

    private final class PumpCancellation: Sendable {
        private let flag = OSAllocatedUnfairLock(initialState: false)
        var isCancelled: Bool { flag.withLock { $0 } }
        func cancel() { flag.withLock { $0 = true } }
    }

    private static func pumpSamples(
        reader: AVAssetReader,
        readerOutput: AVAssetReaderTrackOutput,
        writerInput: AVAssetWriterInput,
        totalDuration: Double,
        gain: Double,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let state = PumpState(reader: reader, readerOutput: readerOutput, writerInput: writerInput)
        let cancellation = PumpCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let queue = DispatchQueue(label: "AudioConverter.pump")
                nonisolated(unsafe) var finished = false
                state.writerInput.requestMediaDataWhenReady(on: queue) {
                    while state.writerInput.isReadyForMoreMediaData {
                        if cancellation.isCancelled {
                            state.reader.cancelReading()
                            state.writerInput.markAsFinished()
                            if !finished {
                                finished = true
                                continuation.resume(throwing: CancellationError())
                            }
                            return
                        }
                        if let rawBuffer = state.readerOutput.copyNextSampleBuffer() {
                            let sampleBuffer = scaledSampleBuffer(rawBuffer, gain: gain)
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
        } onCancel: {
            cancellation.cancel()
            state.reader.cancelReading()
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
