import AppIntents
import Foundation
import UniformTypeIdentifiers

public struct AudioIntentsPackage: AppIntentsPackage {}

public enum AudioIntentOutputFormat: String, AppEnum {
    case m4aAAC
    case m4aALAC
    case wav
    case aiff

    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Audio Format")
    public static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .m4aAAC: "M4A (AAC)",
        .m4aALAC: "Apple Lossless (M4A)",
        .wav: "WAV (PCM)",
        .aiff: "AIFF (PCM)",
    ]

    var format: AudioOutputFormat {
        switch self {
        case .m4aAAC: .m4aAAC
        case .m4aALAC: .m4aALAC
        case .wav: .wav
        case .aiff: .aiff
        }
    }
}

public struct TranscribeAudioIntent: AppIntent {
    public static let title: LocalizedStringResource = "Transcribe Audio"
    public static let description = IntentDescription(
        "Transcribes speech from an audio or video file offline on this device.",
        categoryName: "Audio")
    public static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Media", supportedContentTypes: [.audio, .movie])
    public var file: IntentFile

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let representation = try await file.file(contentType: .item)
        let store = AudioTemporaryStore(
            root: FileManager.default.temporaryDirectory.appending(
                path: "AudioTool-Shortcuts", directoryHint: .isDirectory))
        let staged = try store.makeStagingFile(
            extension: representation.fileURL.pathExtension.isEmpty ? "m4a" : representation.fileURL.pathExtension)
        try? FileManager.default.removeItem(at: staged)
        try AudioFileInspector.coordinatedCopy(from: representation.fileURL, to: staged)
        defer { store.discard(staged) }
        let document = try await SystemAudioTranscriber().transcribe(url: staged, locale: .current) { _ in }
        return .result(value: document.plainText)
    }
}

public struct ConvertAudioIntent: AppIntent {
    public static let title: LocalizedStringResource = "Convert Audio"
    public static let description = IntentDescription(
        "Converts audio or extracts a soundtrack into M4A, Apple Lossless, WAV or AIFF offline.",
        categoryName: "Audio")
    public static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Media", supportedContentTypes: [.audio, .movie])
    public var file: IntentFile

    @Parameter(title: "Format", default: .m4aAAC)
    public var format: AudioIntentOutputFormat

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let representation = try await file.file(contentType: .item)
        let store = AudioTemporaryStore(
            root: FileManager.default.temporaryDirectory.appending(
                path: "AudioTool-Shortcuts", directoryHint: .isDirectory))
        let staged = try store.makeStagingFile(
            extension: representation.fileURL.pathExtension.isEmpty ? "m4a" : representation.fileURL.pathExtension)
        try? FileManager.default.removeItem(at: staged)
        try AudioFileInspector.coordinatedCopy(from: representation.fileURL, to: staged)
        defer { store.discard(staged) }
        let outFormat = format.format
        let outputName = AudioOutputName.make(
            source: representation.fileURL, suffix: outFormat.summarySuffix, pathExtension: outFormat.pathExtension)
        let destination = try store.makeOutput(named: outputName)
        do {
            try await AudioConverter.convert(
                source: staged, output: destination, options: AudioConvertOptions(format: outFormat))
        } catch {
            store.discard(destination)
            throw error
        }
        var result = IntentFile(
            fileURL: destination, filename: outputName, type: outFormat.contentType)
        result.removedOnCompletion = true
        return .result(value: result)
    }
}
