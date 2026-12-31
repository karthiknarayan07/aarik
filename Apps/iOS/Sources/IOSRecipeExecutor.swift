import AppCore
import AudioTool
import FileLabTool
import Foundation
import MediaEngine
import MetadataTool
import PDFTool
import UniformTypeIdentifiers

/// Errors raised when validating or executing an offline iOS workflow recipe.
enum IOSRecipeExecutionError: LocalizedError, Equatable, Sendable {
    case emptyInputs
    case emptySteps
    case noMatchingOutputs(String)

    var errorDescription: String? {
        switch self {
        case .emptyInputs:
            "Choose at least one file before running a recipe."
        case .emptySteps:
            "Add at least one step to the recipe before running it."
        case .noMatchingOutputs(let recipe):
            "None of the chosen files matched the steps in “\(recipe)”."
        }
    }
}

/// Verified outputs and step-by-step log produced by running a workflow recipe on iOS.
struct IOSRecipeRunResult: Equatable, Sendable {
    let outputURLs: [URL]
    let log: [String]
}

/// Executes a chained `WorkflowRecipe` offline on iOS and writes verified outputs into `outputDirectory`.
enum IOSRecipeExecutor: Sendable {
    /// Runs every step in `recipe` against `inputs`, publishing verified non-overwriting outputs into
    /// `outputDirectory`.
    static func run(
        recipe: WorkflowRecipe,
        inputs: [URL],
        outputDirectory: URL,
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> IOSRecipeRunResult {
        guard !inputs.isEmpty else {
            throw IOSRecipeExecutionError.emptyInputs
        }
        guard !recipe.steps.isEmpty else {
            throw IOSRecipeExecutionError.emptySteps
        }

        let scopedOutput = outputDirectory.startAccessingSecurityScopedResource()
        let scopedInputs = inputs.map { ($0, $0.startAccessingSecurityScopedResource()) }
        defer {
            if scopedOutput { outputDirectory.stopAccessingSecurityScopedResource() }
            for (url, started) in scopedInputs where started {
                url.stopAccessingSecurityScopedResource()
            }
        }

        try await runOffMain {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        }

        let stageDir = URL.temporaryDirectory.appending(
            path: "ios-recipe-work-\(UUID().uuidString)", directoryHint: .isDirectory)
        try await runOffMain {
            try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
        }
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
                    try await runOffMain {
                        try PDFProcessor.run(
                            inputs: [url], output: out, operation: .ocr(.accurate), flattenUnsupported: true)
                    }
                    next.append(out)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("OCR completed on \(plural(next.count, "PDF"))")

            case .compressPDF(let presetName):
                let preset = resolvePDFPreset(presetName)
                let pdfs = currentFiles.filter { $0.pathExtension.lowercased() == "pdf" }
                var next: [URL] = []
                for url in pdfs {
                    try Task.checkCancellation()
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (Compressed)",
                        ext: "pdf",
                        in: stageDir)
                    do {
                        try await runOffMain {
                            try PDFProcessor.run(
                                inputs: [url], output: out,
                                operation: .compress(PDFCompressOptions(preset: preset, keepSearchableText: true)),
                                flattenUnsupported: true)
                        }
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

            case .mergePDFs:
                let pdfs = currentFiles.filter { $0.pathExtension.lowercased() == "pdf" }
                if pdfs.count >= 2 {
                    let stem = (pdfs.first?.deletingPathExtension().lastPathComponent ?? recipe.name) + " (Merged)"
                    let out = uniqueURL(stem: stem, ext: "pdf", in: stageDir)
                    try await runOffMain {
                        try PDFProcessor.run(
                            inputs: pdfs, output: out, operation: .merge, flattenUnsupported: true)
                    }
                    currentFiles = [out]
                    didTransformAny = true
                    log.append("Merged \(plural(pdfs.count, "PDF"))")
                } else if pdfs.count == 1 {
                    log.append("Skipped merge (only 1 PDF)")
                } else {
                    log.append("Merged 0 PDFs")
                }

            case .imagesToPDF:
                let images = currentFiles.filter(isImageURL)
                if !images.isEmpty {
                    let stem = (images.first?.deletingPathExtension().lastPathComponent ?? recipe.name) + " (Pack)"
                    let out = uniqueURL(stem: stem, ext: "pdf", in: stageDir)
                    try await runOffMain {
                        try PDFImageConverter.imagesToPDF(
                            images: images, output: out, pageSize: .fitImage)
                    }
                    currentFiles = [out]
                    didTransformAny = true
                    log.append("Combined \(plural(images.count, "image")) into PDF")
                } else {
                    log.append("Combined 0 images")
                }

            case .stripMetadata:
                let supported = currentFiles.filter {
                    MetadataTool.supportedExtensions.contains($0.pathExtension.lowercased())
                }
                var next: [URL] = []
                for url in supported {
                    try Task.checkCancellation()
                    let res = try await runOffMain {
                        try await MetadataScrubber.scrub(
                            sourceURL: url, destinationDirectory: stageDir, options: .shareSafe)
                    }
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
                        try await runOffMain {
                            try await VideoDownscaler().downscale(
                                source: url, output: out, spec: spec, progress: { _ in })
                        }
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
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (Transcript)",
                        ext: "md",
                        in: stageDir)
                    try await runOffMain {
                        let doc = try await SystemAudioTranscriber().transcribe(url: url, locale: .current) { _ in }
                        let rendered = TranscriptExporter.render(doc, as: .markdown)
                        try Data(rendered.utf8).write(to: out, options: .atomic)
                    }
                    next.append(out)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Transcribed \(plural(next.count, "item"))")

            case .convertAudio(let formatName):
                let format = resolveAudioOutputFormat(formatName)
                let audioItems = currentFiles.filter(isAudioOrVideoURL)
                var next: [URL] = []
                for url in audioItems {
                    try Task.checkCancellation()
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (\(format.summarySuffix))",
                        ext: format.pathExtension,
                        in: stageDir)
                    try await runOffMain {
                        try await AudioConverter.convert(
                            source: url,
                            output: out,
                            options: AudioConvertOptions(
                                format: format,
                                bitRate: .kbps192,
                                normalizeLoudness: false))
                    }
                    next.append(out)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Converted \(plural(next.count, "audio file")) to \(format.summarySuffix)")

            case .normalizeAudio:
                let audioItems = currentFiles.filter(isAudioOrVideoURL)
                var next: [URL] = []
                for url in audioItems {
                    try Task.checkCancellation()
                    let format = normalizationFormat(for: url)
                    let out = uniqueURL(
                        stem: url.deletingPathExtension().lastPathComponent + " (Normalized)",
                        ext: format.pathExtension,
                        in: stageDir)
                    try await runOffMain {
                        try await AudioConverter.convert(
                            source: url,
                            output: out,
                            options: AudioConvertOptions(
                                format: format,
                                bitRate: .kbps192,
                                normalizeLoudness: true))
                    }
                    next.append(out)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Normalized loudness on \(plural(next.count, "audio file"))")

            case .createCleanZip:
                let zipInputs = currentFiles
                let stem = zipInputs.first?.deletingPathExtension().lastPathComponent ?? recipe.name
                let out = uniqueURL(stem: stem, ext: "zip", in: stageDir)
                try await runOffMain {
                    try await ArchiveService.createCleanZip(inputs: zipInputs, output: out)
                }
                currentFiles = [out]
                didTransformAny = true
                log.append("Packed clean ZIP")

            case .extractPDFTablesCSV:
                let pdfs = currentFiles.filter { $0.pathExtension.lowercased() == "pdf" }
                var next: [URL] = []
                for url in pdfs {
                    try Task.checkCancellation()
                    let csvURL = try await runOffMain {
                        let report = try await PDFTableExtractor.extract(
                            from: url,
                            options: PDFTableExtractionOptions()
                        )
                        let csv = PDFTableExtractor.renderAll(report.tables, format: .csv)
                        let stem = url.deletingPathExtension().lastPathComponent + " (Tables)"
                        return try PDFTableExtractor.writeExport(
                            csv,
                            baseName: stem,
                            format: .csv,
                            into: stageDir
                        )
                    }
                    next.append(csvURL)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Extracted CSV tables from \(plural(next.count, "PDF"))")

            case .splitPDFByChapters:
                let pdfs = currentFiles.filter { $0.pathExtension.lowercased() == "pdf" }
                var next: [URL] = []
                for url in pdfs {
                    try Task.checkCancellation()
                    let chapterFiles = try await runOffMain {
                        let inspection = try PDFOutlineEditor.inspect(url: url)
                        let items =
                            inspection.items.isEmpty
                            ? try PDFOutlineEditor.autoDetectHeadings(in: url, maxLevel: 1)
                            : inspection.items
                        let result = try await PDFOutlineEditor.splitByChapters(
                            from: url,
                            items: items,
                            includeFrontMatter: true,
                            into: stageDir
                        )
                        return result.chapterFiles
                    }
                    next.append(contentsOf: chapterFiles)
                }
                if !next.isEmpty {
                    currentFiles = next
                    didTransformAny = true
                }
                log.append("Split \(plural(pdfs.count, "PDF")) into \(plural(next.count, "chapter"))")

            case .addEXIFFrame:
                let images = currentFiles.filter(isImageURL)
                if !images.isEmpty {
                    let options = BatchWatermarkFrameOptions(
                        frameStyle: .galleryWhite,
                        showCameraEXIF: true,
                        watermarkPlacement: .none,
                        outputFormat: .jpeg,
                        quality: 0.92,
                        stripGPSMetadata: true
                    )
                    let batchLimit = max(1, BatchImageWatermarkEngine.maxBatchCount)
                    var next: [URL] = []
                    var offset = 0
                    while offset < images.count {
                        try Task.checkCancellation()
                        let end = min(offset + batchLimit, images.count)
                        let chunk = Array(images[offset..<end])
                        let batchResult = try await runOffMain {
                            try await BatchImageWatermarkEngine.processBatch(
                                urls: chunk,
                                options: options,
                                into: stageDir
                            )
                        }
                        next.append(contentsOf: batchResult.outputURLs)
                        offset = end
                    }
                    if !next.isEmpty {
                        currentFiles = next
                        didTransformAny = true
                    }
                    log.append("Framed \(plural(next.count, "image")) with EXIF border")
                } else {
                    log.append("Framed 0 images")
                }

            case .checksumManifest:
                let targets = currentFiles
                var lines: [String] = []
                lines.reserveCapacity(targets.count)
                for url in targets {
                    try Task.checkCancellation()
                    let report = try await runOffMain {
                        try await FileChecksumService.compute(for: url)
                    }
                    lines.append("\(report.sha256)  \(report.fileName)")
                }
                if !lines.isEmpty {
                    let stem =
                        (targets.first?.deletingPathExtension().lastPathComponent ?? recipe.name)
                        + " (SHA-256)"
                    let out = uniqueURL(stem: stem, ext: "txt", in: stageDir)
                    let payload = lines.joined(separator: "\n") + "\n"
                    try await runOffMain {
                        try Data(payload.utf8).write(to: out, options: .atomic)
                    }
                    if didTransformAny || stepIndex < recipe.steps.count - 1 {
                        currentFiles.append(out)
                    } else {
                        currentFiles = [out]
                    }
                    didTransformAny = true
                }
                log.append("Wrote SHA-256 manifest for \(plural(lines.count, "file"))")
            }
        }

        guard didTransformAny else {
            throw IOSRecipeExecutionError.noMatchingOutputs(recipe.name)
        }

        let filesToPublish = currentFiles
        let published = try await runOffMain {
            var outputs: [URL] = []
            for file in filesToPublish {
                let final = try publishAtomically(file, into: outputDirectory)
                outputs.append(final)
            }
            return outputs
        }
        return IOSRecipeRunResult(outputURLs: published, log: log)
    }

    /// Default persistent iOS Documents subfolder where recipe outputs are written for Files and Share access.
    static func defaultOutputDirectory() -> URL {
        let base =
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        return base.appending(path: "Recipes", directoryHint: .isDirectory)
    }

    /// Copies `source` to a hidden partial sibling inside `outputDirectory` and commits it without replacing existing
    /// files, incrementing a `-2`, `-3`, … suffix on collisions.
    static func publishAtomically(_ source: URL, into outputDirectory: URL) throws -> URL {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let stem = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        let partial = outputDirectory.appending(
            path: ".\(stem).partial-\(UUID().uuidString)\(ext.isEmpty ? "" : ".\(ext)")")
        defer { try? FileManager.default.removeItem(at: partial) }
        try FileManager.default.copyItem(at: source, to: partial)

        var counter = 1
        while true {
            try Task.checkCancellation()
            let name: String
            if counter == 1 {
                name = ext.isEmpty ? stem : "\(stem).\(ext)"
            } else {
                name = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            }
            let candidate = outputDirectory.appending(path: name)
            do {
                try AtomicOutput.moveWithoutReplacing(partial, to: candidate)
                return candidate
            } catch let error as POSIXError where error.code == .EEXIST {
                counter += 1
            }
        }
    }

    /// Returns a collision-free file URL inside `dir` without overwriting any existing file.
    static func uniqueURL(stem: String, ext: String, in dir: URL) -> URL {
        var candidate = dir.appending(path: ext.isEmpty ? stem : "\(stem).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            candidate = dir.appending(path: name)
            counter += 1
        }
        return candidate
    }

    private static func runOffMain<T: Sendable>(
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try await work()
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func resolvePDFPreset(_ presetName: String) -> PDFCompressionPreset {
        switch presetName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "smallest", "smaller": .smaller
        case "high": .high
        default: .balanced
        }
    }

    private static func resolveAudioOutputFormat(_ raw: String) -> AudioOutputFormat {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "wav": .wav
        case "aiff", "aif": .aiff
        case "alac", "m4aalac", "lossless": .m4aALAC
        case "m4r", "m4rringtone", "ringtone": .m4rRingtone
        default: .m4aAAC
        }
    }

    private static func normalizationFormat(for source: URL) -> AudioOutputFormat {
        switch source.pathExtension.lowercased() {
        case "wav": .wav
        case "aiff", "aif": .aiff
        case "flac": .m4aALAC
        default: .m4aAAC
        }
    }

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "webp", "gif",
    ]

    private static func isImageURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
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
}
