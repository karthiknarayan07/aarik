@preconcurrency import AVFoundation
import CoreMedia
import Darwin
import Foundation

public enum AudioTrimMode: String, CaseIterable, Identifiable, Sendable {
    case range
    case removeSilence

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .range: "Time Range"
        case .removeSilence: "Remove Silence"
        }
    }

    public var detail: String {
        switch self {
        case .range: "Keep only the portion between Start and End"
        case .removeSilence: "Automatically remove long silent pauses from speech or recordings"
        }
    }
}

public struct AudioTrimOptions: Equatable, Sendable {
    public var mode: AudioTrimMode
    public var startSeconds: Double
    public var endSeconds: Double
    public var minimumSilenceSeconds: Double

    public init(
        mode: AudioTrimMode = .range,
        startSeconds: Double = 0,
        endSeconds: Double = 0,
        minimumSilenceSeconds: Double = 0.8
    ) {
        self.mode = mode
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.minimumSilenceSeconds = minimumSilenceSeconds
    }
}

public struct AudioTrimOutcome: Equatable, Sendable {
    public let originalDuration: Double
    public let outputDuration: Double

    public var secondsRemoved: Double {
        max(0, originalDuration - outputDuration)
    }
}

public enum AudioTrimmer {
    public static func trim(
        source: URL,
        output: URL,
        options: AudioTrimOptions,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> AudioTrimOutcome {
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: output.path) { throw AudioError.exists }

        let asset = AVURLAsset(url: source)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = audioTracks.first else { throw AudioError.noAudio }
        let sourceDuration = try await asset.load(.duration).seconds
        guard sourceDuration.isFinite, sourceDuration > 0 else { throw AudioError.invalidInput }

        let ranges: [CMTimeRange]
        switch options.mode {
        case .range:
            guard options.startSeconds.isFinite, options.endSeconds.isFinite,
                options.startSeconds >= 0, options.endSeconds > options.startSeconds,
                options.endSeconds <= sourceDuration + 0.05
            else {
                throw AudioError.invalidRange
            }
            let clampedEnd = min(options.endSeconds, sourceDuration)
            ranges = [
                CMTimeRange(
                    start: CMTime(seconds: options.startSeconds, preferredTimescale: 600),
                    duration: CMTime(seconds: clampedEnd - options.startSeconds, preferredTimescale: 600)
                )
            ]
        case .removeSilence:
            progress(0.1)
            ranges = try await activeTimeRanges(
                asset: asset,
                track: track,
                totalDuration: sourceDuration,
                minimumSilenceSeconds: max(0.3, options.minimumSilenceSeconds)
            )
            guard !ranges.isEmpty else { throw AudioError.noSpeechDetected }
        }

        try Task.checkCancellation()
        progress(0.5)

        let composition = AVMutableComposition()
        guard
            let compositionTrack = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            throw AudioError.write
        }
        var cursor = CMTime.zero
        for range in ranges {
            try compositionTrack.insertTimeRange(range, of: track, at: cursor)
            cursor = CMTimeAdd(cursor, range.duration)
        }

        let expectedDuration = ranges.reduce(0.0) { $0 + $1.duration.seconds }
        guard expectedDuration > 0.05 else { throw AudioError.noSpeechDetected }

        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial.m4a")
        defer { try? FileManager.default.removeItem(at: partial) }

        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw AudioError.write
        }
        export.metadata = (try? await asset.load(.metadata)) ?? []
        try await export.export(to: partial, as: .m4a)
        try Task.checkCancellation()

        let resultAsset = AVURLAsset(url: partial)
        let resultTracks = try await resultAsset.loadTracks(withMediaType: .audio)
        let actualDuration = try await resultAsset.load(.duration).seconds
        let size = Int64((try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard !resultTracks.isEmpty, size > 0, actualDuration.isFinite,
            abs(actualDuration - expectedDuration) < 0.25
        else {
            throw AudioError.verification("trimmed duration mismatch")
        }

        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? AudioError.exists : AudioError.write
        }
        progress(1)
        return AudioTrimOutcome(originalDuration: sourceDuration, outputDuration: actualDuration)
    }

    private static func activeTimeRanges(
        asset: AVURLAsset,
        track: AVAssetTrack,
        totalDuration: Double,
        minimumSilenceSeconds: Double
    ) async throws -> [CMTimeRange] {
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AudioError.invalidInput }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? AudioError.invalidInput }

        let windowSamples = 800  // 50ms @ 16kHz
        let windowSeconds = Double(windowSamples) / 16_000.0
        let rmsThreshold: Float = 0.012  // ~ -38 dBFS
        var activeFlags: [Bool] = []
        var accumulator: Float = 0
        var accumulatedCount = 0

        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
            guard status == noErr, let pointer else { continue }
            let floatCount = length / MemoryLayout<Float>.size
            let floats = UnsafeRawPointer(pointer).bindMemory(to: Float.self, capacity: floatCount)
            for idx in 0..<floatCount {
                let sample = floats[idx]
                accumulator += sample * sample
                accumulatedCount += 1
                if accumulatedCount == windowSamples {
                    let rms = sqrt(accumulator / Float(windowSamples))
                    activeFlags.append(rms >= rmsThreshold)
                    accumulator = 0
                    accumulatedCount = 0
                }
            }
        }
        if accumulatedCount > 0 {
            let rms = sqrt(accumulator / Float(accumulatedCount))
            activeFlags.append(rms >= rmsThreshold)
        }

        var rawIntervals: [(start: Double, end: Double)] = []
        var currentStart: Double?
        for (idx, isActive) in activeFlags.enumerated() {
            let t0 = Double(idx) * windowSeconds
            let t1 = min(totalDuration, t0 + windowSeconds)
            if isActive {
                if currentStart == nil { currentStart = t0 }
            } else if let start = currentStart {
                rawIntervals.append((start: start, end: t0))
                currentStart = nil
            }
            if idx == activeFlags.count - 1, let start = currentStart {
                rawIntervals.append((start: start, end: t1))
            }
        }

        guard !rawIntervals.isEmpty else { return [] }

        let padding = 0.12
        let padded = rawIntervals.map { (start: max(0, $0.start - padding), end: min(totalDuration, $0.end + padding)) }
        var merged: [(start: Double, end: Double)] = []
        for interval in padded {
            if let last = merged.last, interval.start - last.end < minimumSilenceSeconds {
                merged[merged.count - 1] = (start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }

        return merged.compactMap { interval in
            let dur = interval.end - interval.start
            guard dur > 0.05 else { return nil }
            return CMTimeRange(
                start: CMTime(seconds: interval.start, preferredTimescale: 600),
                duration: CMTime(seconds: dur, preferredTimescale: 600)
            )
        }
    }
}
