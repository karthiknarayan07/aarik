import AppCore
import AudioTool
import FileLabTool
import Foundation
import MediaEngine
import MetadataTool
import PDFTool
import UniformTypeIdentifiers

enum RecipeExecutionError: LocalizedError, Sendable {
    case emptyInputs
    case noMatchingOutputs(String)

    var errorDescription: String? {
        switch self {
        case .emptyInputs:
            "Choose at least one file before running a recipe."
        case .noMatchingOutputs(let recipe):
            "None of the chosen files matched the steps in “\(recipe)”."
        }
    }
}

/// Executes a chained `WorkflowRecipe` on local files and writes verified outputs into `outputDirectory`.
enum RecipeExecutor {
    struct RunResult: Sendable {
        let outputURLs: [URL]
        let log: [String]
    }

    static func run(
        recipe: WorkflowRecipe,
        inputs: [URL],
        outputDirectory: URL,
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> RunResult {
        guard !inputs.isEmpty, !recipe.steps.isEmpty else {
            throw RecipeExecutionError.emptyInputs
        }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let stageDir = URL.temporaryDirectory.appending(
            path: "recipe-work-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stageDir) }

        var currentFiles = inputs
        var didTransformAny = false
        var log: [String] = []

        for (stepIndex, step) in recipe.steps.enumerated() {
            try Task.checkCancellation()
            progress("Step \(stepIndex + 1) of \(recipe.steps.count): \(step.title)")

            switch step {
            case .ocrPDF:
                let pdfs = currentFiles.filter { $0.pathExtension.lowercased() == "pdf" }
                var next: [URL] = []
                for url in pdfs {
                    try Task.checkCancellation()
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (OCR)", ext: "pdf", in: stageDir)
                    try await Task.detached(priority: .userInitiated) {
                        try PDFProcessor.run(
                            inputs: [url], output: out, operation: .ocr(.accurate), flattenUnsupported: true)
                    }.value
                    next.append(out)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("OCR completed on \(plural(next.count, "PDF"))")

            case .compressPDF(let presetName):
                let preset = PDFCompressionPreset(rawValue: presetName) ?? .balanced
                let pdfs = currentFiles.filter { $0.pathExtension.lowercased() == "pdf" }
                var next: [URL] = []
                for url in pdfs {
                    try Task.checkCancellation()
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (Compressed)", ext: "pdf", in: stageDir)
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try PDFProcessor.run(
                                inputs: [url], output: out,
                                operation: .compress(PDFCompressOptions(preset: preset, keepSearchableText: true)),
                                flattenUnsupported: true)
                        }.value
                        next.append(out)
                    } catch PDFError.alreadySmall {
                        next.append(url)
                    }
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Compressed \(plural(next.count, "PDF"))")

            case .stripMetadata:
                let supported = currentFiles.filter {
                    MetadataTool.supportedExtensions.contains($0.pathExtension.lowercased())
                }
                var next: [URL] = []
                for url in supported {
                    try Task.checkCancellation()
                    let res = try await MetadataScrubber.scrub(
                        sourceURL: url, destinationDirectory: stageDir, options: .shareSafe)
                    next.append(res.outputURL)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Scrubbed metadata on \(plural(next.count, "file"))")

            case .shrinkVideo(let shortSide, let bitrateMbps):
                let videos = currentFiles.filter(isVideoURL)
                var next: [URL] = []
                let spec = DownscaleSpec(
                    targetShortSide: shortSide,
                    averageBitRate: max(1, bitrateMbps) * 1_000_000,
                    codec: .hevcKeepHDR)
                for url in videos {
                    try Task.checkCancellation()
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (\(shortSide)p)",
                        ext: "mov",
                        in: stageDir)
                    do {
                        try await VideoDownscaler().downscale(
                            source: url, output: out, spec: spec, progress: { _ in })
                        next.append(out)
                    } catch DownscaleError.sourceAlreadySmall {
                        next.append(url)
                    }
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Shrank \(plural(next.count, "video"))")

            case .transcribeAudio:
                let audioItems = currentFiles.filter(isAudioOrVideoURL)
                var next: [URL] = []
                for url in audioItems {
                    try Task.checkCancellation()
                    let doc = try await SystemAudioTranscriber().transcribe(url: url, locale: .current) { _ in }
                    let rendered = TranscriptExporter.render(doc, as: .markdown)
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (Transcript)",
                        ext: "md",
                        in: stageDir)
                    try Data(rendered.utf8).write(to: out)
                    next.append(out)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Transcribed \(plural(next.count, "item"))")

            case .createCleanZip:
                let stem = currentFiles.first?.deletingPathExtension().lastPathComponent ?? recipe.name
                let out = uniqueURL(stem: stem, ext: "zip", in: stageDir)
                try await ArchiveService.createCleanZip(inputs: currentFiles, output: out)
                currentFiles = [out]
                didTransformAny = true
                log.append("Packed clean ZIP")
            }
        }

        guard didTransformAny else {
            throw RecipeExecutionError.noMatchingOutputs(recipe.name)
        }

        var published: [URL] = []
        for file in currentFiles {
            let final = uniqueURL(
                stem: file.deletingPathExtension().lastPathComponent,
                ext: file.pathExtension,
                in: outputDirectory)
            try FileManager.default.copyItem(at: file, to: final)
            published.append(final)
        }
        return RunResult(outputURLs: published, log: log)
    }

    private static func isVideoURL(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .movie)
    }

    private static func isAudioOrVideoURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["m4a", "mp3", "wav", "aiff", "aif", "caf", "flac", "aac", "opus", "ogg"].contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }

    private static func plural(_ count: Int, _ singular: String) -> String {
        count == 1 ? "1 \(singular)" : "\(count) \(singular)s"
    }

    private static func uniqueURL(stem: String, ext: String, in dir: URL) -> URL {
        var candidate = dir.appending(path: ext.isEmpty ? stem : "\(stem).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            candidate = dir.appending(path: name)
            counter += 1
        }
        return candidate
    }
}
