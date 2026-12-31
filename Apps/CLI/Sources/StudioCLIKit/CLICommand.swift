import AudioTool
import FileLabTool
import Foundation
import MediaEngine
import MetadataTool
import PDFTool

public enum CLICommand: Equatable, Sendable {
    case help
    case shrink(input: String, output: String, shortSide: Int?, h264: Bool, targetMB: Double?)
    case pdfCompress(input: String, output: String, preset: PDFCompressionPreset, targetMB: Double?)
    case pdfOCR(input: String, output: String)
    case scrub(input: String, output: String)
    case transcribe(input: String, format: TranscriptExportFormat)
    case checksum(input: String, expected: String?)
    case zip(inputs: [String], output: String)
}

public enum CLIParseError: Error, Equatable, LocalizedError {
    case usage(String)

    public var errorDescription: String? {
        switch self {
        case .usage(let message): message
        }
    }
}

public enum CLIRunError: Error, Equatable, LocalizedError {
    case outputExists(String)
    case checksumMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .outputExists(let path):
            "Output file already exists and will not be overwritten: \(path)"
        case .checksumMismatch(let expected, let actual):
            "MISMATCH expected \(expected), got \(actual)"
        }
    }
}

public enum CLIParser {
    public static let helpText = """
        usage:
          studiocli shrink <in> <out> [--short-side N] [--h264] [--target-mb N]
          studiocli pdf compress <in> <out> [--preset smaller|balanced|high] [--target-mb N]
          studiocli pdf ocr <in> <out>
          studiocli scrub <in> <out>
          studiocli transcribe <in> [--format txt|md|srt|vtt]
          studiocli checksum <file> [--expect HEX]
          studiocli zip <in…> <out.zip>
        """

    public static func parse(_ args: [String]) throws -> CLICommand {
        guard let first = args.first else {
            throw CLIParseError.usage(helpText)
        }
        switch first {
        case "--help", "-h", "help":
            return .help

        case "shrink":
            guard args.count >= 3 else { throw CLIParseError.usage(helpText) }
            let input = args[1]
            let output = args[2]
            var shortSide: Int? = 1080
            var h264 = false
            var targetMB: Double?
            var i = 3
            while i < args.count {
                switch args[i] {
                case "--short-side":
                    i += 1
                    guard i < args.count, let v = Int(args[i]), v > 0 else { throw CLIParseError.usage(helpText) }
                    shortSide = v
                case "--h264":
                    h264 = true
                case "--target-mb":
                    i += 1
                    guard i < args.count, let mb = Double(args[i]), mb.isFinite, mb > 0 else {
                        throw CLIParseError.usage(helpText)
                    }
                    targetMB = mb
                default:
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                i += 1
            }
            return .shrink(input: input, output: output, shortSide: shortSide, h264: h264, targetMB: targetMB)

        case "pdf":
            guard args.count >= 4 else { throw CLIParseError.usage(helpText) }
            switch args[1] {
            case "compress":
                let input = args[2]
                let output = args[3]
                var preset = PDFCompressionPreset.balanced
                var targetMB: Double?
                var i = 4
                while i < args.count {
                    switch args[i] {
                    case "--preset":
                        i += 1
                        guard i < args.count, let p = PDFCompressionPreset(rawValue: args[i]) else {
                            throw CLIParseError.usage(helpText)
                        }
                        preset = p
                    case "--target-mb":
                        i += 1
                        guard i < args.count, let mb = Double(args[i]), mb.isFinite, mb > 0 else {
                            throw CLIParseError.usage(helpText)
                        }
                        targetMB = mb
                    default:
                        throw CLIParseError.usage("Unknown option: \(args[i])")
                    }
                    i += 1
                }
                return .pdfCompress(input: input, output: output, preset: preset, targetMB: targetMB)

            case "ocr":
                guard args.count == 4 else { throw CLIParseError.usage(helpText) }
                return .pdfOCR(input: args[2], output: args[3])

            default:
                throw CLIParseError.usage(helpText)
            }

        case "scrub":
            guard args.count == 3 else { throw CLIParseError.usage(helpText) }
            return .scrub(input: args[1], output: args[2])

        case "transcribe":
            guard args.count >= 2 else { throw CLIParseError.usage(helpText) }
            let input = args[1]
            var format = TranscriptExportFormat.txt
            if args.count == 4, args[2] == "--format" {
                let raw = args[3].lowercased()
                if raw == "md" {
                    format = .markdown
                } else if let parsed = TranscriptExportFormat(rawValue: raw) {
                    format = parsed
                } else {
                    throw CLIParseError.usage(helpText)
                }
            } else if args.count != 2 {
                throw CLIParseError.usage(helpText)
            }
            return .transcribe(input: input, format: format)

        case "checksum":
            guard args.count >= 2 else { throw CLIParseError.usage(helpText) }
            let input = args[1]
            var expected: String?
            if args.count == 4, args[2] == "--expect" {
                expected = args[3]
            } else if args.count != 2 {
                throw CLIParseError.usage(helpText)
            }
            return .checksum(input: input, expected: expected)

        case "zip":
            guard args.count >= 3 else { throw CLIParseError.usage(helpText) }
            let inputs = Array(args[1..<(args.count - 1)])
            let output = args[args.count - 1]
            return .zip(inputs: inputs, output: output)

        default:
            throw CLIParseError.usage(helpText)
        }
    }
}

public enum CLIRunner {
    public static func execute(_ command: CLICommand) async throws -> String {
        switch command {
        case .help:
            return CLIParser.helpText

        case .shrink(let input, let output, let shortSide, let h264, let targetMB):
            let spec = DownscaleSpec(
                targetShortSide: shortSide,
                averageBitRate: 8_000_000,
                codec: h264 ? .h264Compatible : .hevcKeepHDR,
                targetByteSize: targetMB.map { Int64(($0 * 1_000_000).rounded()) }
            )
            let outURL = URL(filePath: output)
            try await VideoDownscaler().downscale(
                source: URL(filePath: input),
                output: outURL,
                spec: spec,
                progress: { _ in })
            let writtenBytes = Int64((try? outURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let after = writtenBytes.formatted(.byteCount(style: .file))
            return "Wrote \(output) (\(after))"

        case .pdfCompress(let input, let output, let preset, let targetMB):
            let options = PDFCompressOptions(
                preset: preset,
                keepSearchableText: true,
                targetByteSize: targetMB.map { Int64(($0 * 1_000_000).rounded()) }
            )
            try PDFProcessor.run(
                inputs: [URL(filePath: input)],
                output: URL(filePath: output),
                operation: .compress(options),
                flattenUnsupported: true)
            return "Compressed \(output)"

        case .pdfOCR(let input, let output):
            try PDFProcessor.run(
                inputs: [URL(filePath: input)],
                output: URL(filePath: output),
                operation: .ocr(.accurate),
                flattenUnsupported: true)
            return "OCR PDF written to \(output)"

        case .scrub(let input, let output):
            let outURL = URL(filePath: output)
            guard !FileManager.default.fileExists(atPath: outURL.path) else {
                throw CLIRunError.outputExists(output)
            }
            let destDir = outURL.deletingLastPathComponent()
            let res = try await MetadataScrubber.scrub(
                sourceURL: URL(filePath: input),
                destinationDirectory: destDir,
                options: .shareSafe)
            if res.outputURL.standardizedFileURL != outURL.standardizedFileURL {
                do {
                    try AtomicOutput.moveWithoutReplacing(res.outputURL, to: outURL)
                } catch {
                    try? FileManager.default.removeItem(at: res.outputURL)
                    throw error
                }
            }
            let tagWord = res.removedItems.count == 1 ? "tag" : "tags"
            return "Scrubbed \(res.removedItems.count) \(tagWord) into \(output)"

        case .transcribe(let input, let format):
            let doc = try await SystemAudioTranscriber().transcribe(
                url: URL(filePath: input), locale: .current, progress: { _ in })
            return TranscriptExporter.render(doc, as: format)

        case .checksum(let input, let expected):
            let report = try await FileChecksumService.compute(for: URL(filePath: input))
            if let expected {
                let normalized = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let actual = normalized.count == report.sha512.count ? report.sha512 : report.sha256
                guard report.matches(expected: expected) == true else {
                    throw CLIRunError.checksumMismatch(expected: expected, actual: actual)
                }
                return "MATCH \(actual)"
            }
            return "SHA256 \(report.sha256)\nSHA512 \(report.sha512)"

        case .zip(let inputs, let output):
            try await ArchiveService.createCleanZip(
                inputs: inputs.map { URL(filePath: $0) },
                output: URL(filePath: output))
            return "Archive created at \(output)"
        }
    }
}
