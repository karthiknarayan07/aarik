import AppCore
import AudioTool
import FileLabTool
import Foundation
import MediaEngine
import MetadataTool
import PDFTool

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
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let stageDir = URL.temporaryDirectory.appending(
            path: "recipe-work-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stageDir) }

        var currentFiles = inputs
        var log: [String] = []

        for (stepIndex, step) in recipe.steps.enumerated() {
            try Task.checkCancellation()
            progress("Step \(stepIndex + 1) of \(recipe.steps.count): \(step.title)")

            switch step {
            case .ocrPDF:
                var next: [URL] = []
                for url in currentFiles where url.pathExtension.lowercased() == "pdf" {
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (OCR)", ext: "pdf", in: stageDir)
                    try PDFProcessor.run(
                        inputs: [url], output: out, operation: .ocr(.accurate), flattenUnsupported: true)
                    next.append(out)
                }
                if !next.isEmpty { currentFiles = next }
                log.append("OCR completed on \(next.count) PDF(s)")

            case .compressPDF(let presetName):
                let preset = PDFCompressionPreset(rawValue: presetName) ?? .balanced
                var next: [URL] = []
                for url in currentFiles where url.pathExtension.lowercased() == "pdf" {
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (Compressed)", ext: "pdf", in: stageDir)
                    do {
                        try PDFProcessor.run(
                            inputs: [url], output: out,
                            operation: .compress(PDFCompressOptions(preset: preset, keepSearchableText: true)),
                            flattenUnsupported: true)
                        next.append(out)
                    } catch PDFError.alreadySmall {
                        next.append(url)
                    }
                }
                if !next.isEmpty { currentFiles = next }
                log.append("Compressed \(next.count) PDF(s)")

            case .stripMetadata:
                var next: [URL] = []
                for url in currentFiles where MetadataTool.supportedExtensions.contains(url.pathExtension.lowercased())
                {
                    let res = try await MetadataScrubber.scrub(
                        sourceURL: url, destinationDirectory: stageDir, options: .shareSafe)
                    next.append(res.outputURL)
                }
                if !next.isEmpty { currentFiles = next }
                log.append("Scrubbed metadata on \(next.count) file(s)")

            case .shrinkVideo(let shortSide, let bitrateMbps):
                var next: [URL] = []
                let spec = DownscaleSpec(
                    targetShortSide: shortSide,
                    averageBitRate: max(1, bitrateMbps) * 1_000_000,
                    codec: .hevcKeepHDR)
                for url in currentFiles {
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
                if !next.isEmpty { currentFiles = next }
                log.append("Shrank \(next.count) video(s)")

            case .transcribeAudio:
                var next: [URL] = []
                for url in currentFiles {
                    let doc = try await SystemAudioTranscriber().transcribe(url: url, locale: .current) { _ in }
                    let rendered = TranscriptExporter.render(doc, as: .markdown)
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (Transcript)",
                        ext: "md",
                        in: stageDir)
                    try Data(rendered.utf8).write(to: out)
                    next.append(out)
                }
                if !next.isEmpty { currentFiles = next }
                log.append("Transcribed \(next.count) item(s)")

            case .createCleanZip:
                let stem = currentFiles.first?.deletingPathExtension().lastPathComponent ?? recipe.name
                let out = uniqueURL(stem: stem, ext: "zip", in: stageDir)
                try await ArchiveService.createCleanZip(inputs: currentFiles, output: out)
                currentFiles = [out]
                log.append("Packed clean ZIP")
            }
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
