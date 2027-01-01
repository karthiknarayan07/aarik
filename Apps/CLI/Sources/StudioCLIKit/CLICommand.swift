import AppCore
import AudioTool
import CleanerTool
import FileLabTool
import Foundation
import MediaEngine
import MetadataTool
import PDFTool

public enum CLIDevOperation: Equatable, Sendable {
    case jsonPretty(String)
    case jsonMinify(String)
    case base64Encode(String, urlSafe: Bool)
    case base64Decode(String)
    case urlEncode(String)
    case urlDecode(String)
    case jwtDecode(String)
    case uuid(lowercase: Bool)
}

public enum CLISettingsOperation: Equatable, Sendable {
    case export(output: String)
    case `import`(input: String)
    case reset
}

public enum CLIAppOperation: Equatable, Sendable {
    case status
    case jobs
    case pause
    case resume
    case enqueue(paths: [String])
    case runRecipe(name: String, paths: [String])
}

public enum CLIManifestVerifyFormat: String, Equatable, Sendable {
    case markdown
    case csv
}

public enum CLICommand: Equatable, Sendable {
    case help
    case shrink(input: String, output: String, shortSide: Int?, h264: Bool, targetMB: Double?)
    case pdfCompress(input: String, output: String, preset: PDFCompressionPreset, targetMB: Double?)
    case pdfOCR(input: String, output: String)
    case pdfMerge(inputs: [String], output: String)
    case pdfSplit(input: String, every: Int, outputDirectory: String)
    case pdfTables(input: String, format: PDFTableExportFormat, outputDirectory: String?, forceOCR: Bool)
    case pdfOutline(input: String, detect: Bool, splitDirectory: String?, includeFrontMatter: Bool)
    case cleanAudit(folder: String, json: Bool)
    case dev(CLIDevOperation)
    case settings(CLISettingsOperation)
    case app(CLIAppOperation, bundleID: String?)
    case scrub(input: String, output: String)
    case transcribe(input: String, format: TranscriptExportFormat)
    case checksum(input: String, expected: String?)
    case zip(inputs: [String], output: String)
    case zipPeek(archive: String, json: Bool, includeJunk: Bool)
    case zipExtract(
        archive: String,
        entries: [String],
        outputDirectory: String,
        flatten: Bool,
        includeJunk: Bool
    )
    case imageFrame(
        inputs: [String],
        outputDirectory: String,
        style: ImageFrameStyle,
        watermark: String?,
        tiled: Bool,
        stripGPS: Bool
    )
    case table(
        input: String,
        format: DataTableFormat,
        filter: String?,
        sortColumn: Int?,
        descending: Bool,
        stats: Bool,
        outputDirectory: String?
    )
    case manifestGenerate(
        folder: String,
        algorithm: ChecksumManifestAlgorithm,
        outputDirectory: String?,
        includeJunk: Bool
    )
    case manifestVerify(
        folder: String,
        manifest: String,
        format: CLIManifestVerifyFormat,
        includeJunk: Bool
    )

    public static let usageText = """
        usage:
          studiocli shrink <in> <out> [--short-side N] [--h264] [--target-mb N]
          studiocli pdf compress <in> <out> [--preset smaller|balanced|high] [--target-mb N]
          studiocli pdf ocr <in> <out>
          studiocli pdf merge <in1.pdf> <in2.pdf> […] -o <out.pdf>
          studiocli pdf split <in.pdf> --every <N> -o <outputDir>
          studiocli pdf tables <in.pdf> [--format csv|tsv|json|md] [--output <dir>] [--ocr]
          studiocli pdf outline <in.pdf> [--toc] [--detect] [--split <dir>] [--front-matter]
          studiocli clean audit <folder> [--json]
          studiocli dev json <pretty|minify> <input>
          studiocli dev base64 <encode|decode> [--url-safe] <input>
          studiocli dev url <encode|decode> <input>
          studiocli dev jwt [decode] <token>
          studiocli dev uuid [--lowercase]
          studiocli settings <export <file.json>|import <file.json>|reset>
          studiocli app [--bundle-id ID] <status|jobs|pause|resume|enqueue <file…>|recipe <name> <file…>>
          studiocli scrub <in> <out>
          studiocli transcribe <in> [--format txt|md|srt|vtt]
          studiocli checksum <file> [--expect HEX]
          studiocli zip <in…> <out.zip>
          studiocli zip peek <archive.zip> [--json] [--include-junk]
          studiocli zip extract <archive.zip> --entries <p1,p2> --output <dir> [--flatten] [--include-junk]
          studiocli image frame <in…> --output <dir> [--style classic|polaroid|minimal|cinema] \
        [--watermark <text>] [--tiled] [--strip-gps]
          studiocli table <in.csv|tsv|json> [--format csv|tsv|json|md] [--filter <query>] \
        [--sort <columnIndex>] [--desc] [--stats] [--output <dir>]
          studiocli manifest generate <folder> [--algorithm sha256|sha512] [--output <dir>] [--include-junk]
          studiocli manifest verify <folder> --manifest <file> [--format md|csv] [--include-junk]
        """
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
    case pathNotFound(String)
    case notADirectory(String)
    case automationDenied(String)
    case automationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .outputExists(let path):
            "Output file already exists and will not be overwritten: \(path)"
        case .checksumMismatch(let expected, let actual):
            "MISMATCH expected \(expected), got \(actual)"
        case .pathNotFound(let path):
            "Path does not exist: \(path)"
        case .notADirectory(let path):
            "Expected a folder path: \(path)"
        case .automationDenied(let detail):
            "Automation permission denied (\(detail)). Grant access in System Settings → Privacy & Security "
                + "→ Automation, or run from an interactive desktop session."
        case .automationFailed(let detail):
            "Live app command failed: \(detail)"
        }
    }
}

public enum CLIParser {
    public static var helpText: String { CLICommand.usageText }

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
            guard args.count >= 3 else { throw CLIParseError.usage(helpText) }
            switch args[1] {
            case "compress":
                guard args.count >= 4 else { throw CLIParseError.usage(helpText) }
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

            case "merge":
                return try parsePDFMerge(Array(args.dropFirst(2)))

            case "split":
                return try parsePDFSplit(Array(args.dropFirst(2)))

            case "tables":
                return try parsePDFTables(Array(args.dropFirst(2)))

            case "outline":
                return try parsePDFOutline(Array(args.dropFirst(2)))

            default:
                throw CLIParseError.usage(helpText)
            }

        case "clean":
            return try parseClean(Array(args.dropFirst()))

        case "dev":
            return try parseDev(Array(args.dropFirst()))

        case "settings":
            return try parseSettings(Array(args.dropFirst()))

        case "app":
            return try parseApp(Array(args.dropFirst()))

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
            if args.count >= 2, args[1] == "peek" {
                return try parseZipPeek(Array(args.dropFirst(2)))
            }
            if args.count >= 2, args[1] == "extract" {
                return try parseZipExtract(Array(args.dropFirst(2)))
            }
            guard args.count >= 3 else { throw CLIParseError.usage(helpText) }
            let inputs = Array(args[1..<(args.count - 1)])
            let output = args[args.count - 1]
            return .zip(inputs: inputs, output: output)

        case "image":
            return try parseImage(Array(args.dropFirst()))

        case "table":
            return try parseTable(Array(args.dropFirst()))

        case "manifest":
            return try parseManifest(Array(args.dropFirst()))

        default:
            throw CLIParseError.usage(helpText)
        }
    }

    private static func parsePDFMerge(_ args: [String]) throws -> CLICommand {
        var inputs: [String] = []
        var output: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "-o", "--output":
                i += 1
                guard i < args.count, output == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                output = args[i]
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                inputs.append(args[i])
            }
            i += 1
        }
        guard inputs.count >= 2, let output else {
            throw CLIParseError.usage(helpText)
        }
        return .pdfMerge(inputs: inputs, output: output)
    }

    private static func parsePDFSplit(_ args: [String]) throws -> CLICommand {
        var input: String?
        var every: Int?
        var outputDirectory: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--every":
                i += 1
                guard i < args.count, every == nil, let count = Int(args[i]), count >= 1 else {
                    throw CLIParseError.usage(helpText)
                }
                every = count
            case "-o", "--output":
                i += 1
                guard i < args.count, outputDirectory == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                outputDirectory = args[i]
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard input == nil else {
                    throw CLIParseError.usage(helpText)
                }
                input = args[i]
            }
            i += 1
        }
        guard let input, let every, let outputDirectory else {
            throw CLIParseError.usage(helpText)
        }
        return .pdfSplit(input: input, every: every, outputDirectory: outputDirectory)
    }

    private static func parseClean(_ args: [String]) throws -> CLICommand {
        guard args.count >= 2, args[0] == "audit" else {
            throw CLIParseError.usage(helpText)
        }
        var folder: String?
        var json = false
        var i = 1
        while i < args.count {
            switch args[i] {
            case "--json":
                json = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard folder == nil else {
                    throw CLIParseError.usage(helpText)
                }
                folder = args[i]
            }
            i += 1
        }
        guard let folder else {
            throw CLIParseError.usage(helpText)
        }
        return .cleanAudit(folder: folder, json: json)
    }

    private static func parseDev(_ args: [String]) throws -> CLICommand {
        guard let tool = args.first else {
            throw CLIParseError.usage(helpText)
        }
        switch tool {
        case "json":
            guard args.count == 3 else { throw CLIParseError.usage(helpText) }
            switch args[1] {
            case "pretty":
                return .dev(.jsonPretty(args[2]))
            case "minify":
                return .dev(.jsonMinify(args[2]))
            default:
                throw CLIParseError.usage(helpText)
            }

        case "base64":
            guard args.count >= 3 else { throw CLIParseError.usage(helpText) }
            switch args[1] {
            case "encode":
                if args.count == 3 {
                    return .dev(.base64Encode(args[2], urlSafe: false))
                }
                if args.count == 4, args[2] == "--url-safe" {
                    return .dev(.base64Encode(args[3], urlSafe: true))
                }
                if args.count == 4, args[3] == "--url-safe" {
                    return .dev(.base64Encode(args[2], urlSafe: true))
                }
                throw CLIParseError.usage(helpText)
            case "decode":
                guard args.count == 3 else { throw CLIParseError.usage(helpText) }
                return .dev(.base64Decode(args[2]))
            default:
                throw CLIParseError.usage(helpText)
            }

        case "url":
            guard args.count == 3 else { throw CLIParseError.usage(helpText) }
            switch args[1] {
            case "encode":
                return .dev(.urlEncode(args[2]))
            case "decode":
                return .dev(.urlDecode(args[2]))
            default:
                throw CLIParseError.usage(helpText)
            }

        case "jwt":
            if args.count == 2, args[1] != "decode", args[1] != "encode" {
                return .dev(.jwtDecode(args[1]))
            }
            if args.count == 3, args[1] == "decode" {
                return .dev(.jwtDecode(args[2]))
            }
            throw CLIParseError.usage(helpText)

        case "uuid":
            if args.count == 1 {
                return .dev(.uuid(lowercase: false))
            }
            if args.count == 2, args[1] == "--lowercase" {
                return .dev(.uuid(lowercase: true))
            }
            throw CLIParseError.usage(helpText)

        default:
            throw CLIParseError.usage(helpText)
        }
    }

    private static func parseSettings(_ args: [String]) throws -> CLICommand {
        guard let action = args.first else {
            throw CLIParseError.usage(helpText)
        }
        switch action {
        case "export":
            guard args.count == 2, !args[1].isEmpty, !args[1].hasPrefix("-") else {
                throw CLIParseError.usage(helpText)
            }
            return .settings(.export(output: args[1]))
        case "import":
            guard args.count == 2, !args[1].isEmpty, !args[1].hasPrefix("-") else {
                throw CLIParseError.usage(helpText)
            }
            return .settings(.import(input: args[1]))
        case "reset":
            guard args.count == 1 else {
                throw CLIParseError.usage(helpText)
            }
            return .settings(.reset)
        default:
            throw CLIParseError.usage(helpText)
        }
    }

    private static func parseApp(_ args: [String]) throws -> CLICommand {
        var remaining = args
        var bundleID: String?
        if remaining.first == "--bundle-id" {
            guard remaining.count >= 2, !remaining[1].isEmpty, !remaining[1].hasPrefix("-") else {
                throw CLIParseError.usage(helpText)
            }
            bundleID = remaining[1]
            remaining = Array(remaining.dropFirst(2))
        }
        guard let action = remaining.first else {
            throw CLIParseError.usage(helpText)
        }
        switch action {
        case "status":
            guard remaining.count == 1 else { throw CLIParseError.usage(helpText) }
            return .app(.status, bundleID: bundleID)
        case "jobs":
            guard remaining.count == 1 else { throw CLIParseError.usage(helpText) }
            return .app(.jobs, bundleID: bundleID)
        case "pause":
            guard remaining.count == 1 else { throw CLIParseError.usage(helpText) }
            return .app(.pause, bundleID: bundleID)
        case "resume":
            guard remaining.count == 1 else { throw CLIParseError.usage(helpText) }
            return .app(.resume, bundleID: bundleID)
        case "enqueue":
            let paths = Array(remaining.dropFirst())
            guard !paths.isEmpty, paths.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") }) else {
                throw CLIParseError.usage(helpText)
            }
            return .app(.enqueue(paths: paths), bundleID: bundleID)
        case "recipe":
            guard remaining.count >= 3 else { throw CLIParseError.usage(helpText) }
            let name = remaining[1]
            let paths = Array(remaining.dropFirst(2))
            guard !name.isEmpty, !name.hasPrefix("-"),
                paths.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") })
            else {
                throw CLIParseError.usage(helpText)
            }
            return .app(.runRecipe(name: name, paths: paths), bundleID: bundleID)
        default:
            throw CLIParseError.usage(helpText)
        }
    }

    private static func parsePDFTables(_ args: [String]) throws -> CLICommand {
        var input: String?
        var format: PDFTableExportFormat?
        var outputDirectory: String?
        var forceOCR = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--format":
                i += 1
                guard i < args.count, format == nil else {
                    throw CLIParseError.usage(helpText)
                }
                let raw = args[i].lowercased()
                if raw == "md" {
                    format = .markdown
                } else if let parsed = PDFTableExportFormat(rawValue: raw) {
                    format = parsed
                } else {
                    throw CLIParseError.usage(helpText)
                }
            case "-o", "--output":
                i += 1
                guard i < args.count, outputDirectory == nil, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                outputDirectory = args[i]
            case "--ocr":
                forceOCR = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard input == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                input = args[i]
            }
            i += 1
        }
        guard let input else {
            throw CLIParseError.usage(helpText)
        }
        return .pdfTables(
            input: input,
            format: format ?? .csv,
            outputDirectory: outputDirectory,
            forceOCR: forceOCR
        )
    }

    private static func parsePDFOutline(_ args: [String]) throws -> CLICommand {
        var input: String?
        var showTOC = false
        var detect = false
        var splitDirectory: String?
        var includeFrontMatter = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--toc":
                showTOC = true
            case "--detect":
                detect = true
            case "--split":
                i += 1
                guard i < args.count, splitDirectory == nil, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                splitDirectory = args[i]
            case "--front-matter":
                includeFrontMatter = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard input == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                input = args[i]
            }
            i += 1
        }
        guard let input else {
            throw CLIParseError.usage(helpText)
        }
        if showTOC && splitDirectory != nil {
            throw CLIParseError.usage("Cannot combine --toc with --split.")
        }
        if includeFrontMatter && splitDirectory == nil {
            throw CLIParseError.usage("--front-matter requires --split <dir>.")
        }
        return .pdfOutline(
            input: input,
            detect: detect,
            splitDirectory: splitDirectory,
            includeFrontMatter: includeFrontMatter
        )
    }

    private static func parseZipPeek(_ args: [String]) throws -> CLICommand {
        var archive: String?
        var json = false
        var includeJunk = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--json":
                json = true
            case "--include-junk":
                includeJunk = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard archive == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                archive = args[i]
            }
            i += 1
        }
        guard let archive else {
            throw CLIParseError.usage(helpText)
        }
        return .zipPeek(archive: archive, json: json, includeJunk: includeJunk)
    }

    private static func parseZipExtract(_ args: [String]) throws -> CLICommand {
        var archive: String?
        var entries: [String] = []
        var outputDirectory: String?
        var flatten = false
        var includeJunk = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--entries":
                i += 1
                guard i < args.count, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                let parsed = args[i]
                    .split(separator: ",")
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                guard !parsed.isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                entries.append(contentsOf: parsed)
            case "-o", "--output":
                i += 1
                guard i < args.count, outputDirectory == nil, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                outputDirectory = args[i]
            case "--flatten":
                flatten = true
            case "--include-junk":
                includeJunk = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard archive == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                archive = args[i]
            }
            i += 1
        }
        guard let archive, !entries.isEmpty, let outputDirectory else {
            throw CLIParseError.usage(helpText)
        }
        return .zipExtract(
            archive: archive,
            entries: entries,
            outputDirectory: outputDirectory,
            flatten: flatten,
            includeJunk: includeJunk
        )
    }

    private static func parseImage(_ args: [String]) throws -> CLICommand {
        guard let action = args.first else {
            throw CLIParseError.usage(helpText)
        }
        switch action {
        case "frame":
            return try parseImageFrame(Array(args.dropFirst()))
        default:
            throw CLIParseError.usage(helpText)
        }
    }

    private static func parseImageFrame(_ args: [String]) throws -> CLICommand {
        var inputs: [String] = []
        var outputDirectory: String?
        var style: ImageFrameStyle?
        var watermark: String?
        var tiled = false
        var stripGPS = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "-o", "--output":
                i += 1
                guard i < args.count, outputDirectory == nil, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                outputDirectory = args[i]
            case "--style":
                i += 1
                guard i < args.count, style == nil, let parsed = parseImageFrameStyle(args[i]) else {
                    throw CLIParseError.usage(helpText)
                }
                style = parsed
            case "--watermark":
                i += 1
                guard i < args.count, watermark == nil, !args[i].isEmpty, !args[i].hasPrefix("--") else {
                    throw CLIParseError.usage(helpText)
                }
                watermark = args[i]
            case "--tiled":
                tiled = true
            case "--strip-gps":
                stripGPS = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                inputs.append(args[i])
            }
            i += 1
        }
        guard !inputs.isEmpty, let outputDirectory else {
            throw CLIParseError.usage(helpText)
        }
        return .imageFrame(
            inputs: inputs,
            outputDirectory: outputDirectory,
            style: style ?? .galleryWhite,
            watermark: watermark,
            tiled: tiled,
            stripGPS: stripGPS
        )
    }

    private static func parseImageFrameStyle(_ raw: String) -> ImageFrameStyle? {
        switch raw.lowercased() {
        case "classic", "gallery-white", "white":
            .galleryWhite
        case "polaroid":
            .polaroid
        case "minimal", "none":
            .none
        case "cinema", "gallery-dark", "dark", "obsidian":
            .galleryDark
        default:
            nil
        }
    }

    private static func parseTable(_ args: [String]) throws -> CLICommand {
        var input: String?
        var format: DataTableFormat?
        var filter: String?
        var sortColumn: Int?
        var descending = false
        var stats = false
        var outputDirectory: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--format":
                i += 1
                guard i < args.count, format == nil, let parsed = parseDataTableFormat(args[i]) else {
                    throw CLIParseError.usage(helpText)
                }
                format = parsed
            case "--filter":
                i += 1
                guard i < args.count, filter == nil, !args[i].isEmpty, !args[i].hasPrefix("--") else {
                    throw CLIParseError.usage(helpText)
                }
                filter = args[i]
            case "--sort":
                i += 1
                guard i < args.count, sortColumn == nil, let column = Int(args[i]), column >= 0 else {
                    throw CLIParseError.usage(helpText)
                }
                sortColumn = column
            case "--desc":
                descending = true
            case "--stats":
                stats = true
            case "-o", "--output":
                i += 1
                guard i < args.count, outputDirectory == nil, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                outputDirectory = args[i]
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard input == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                input = args[i]
            }
            i += 1
        }
        guard let input else {
            throw CLIParseError.usage(helpText)
        }
        if descending && sortColumn == nil {
            throw CLIParseError.usage("--desc requires --sort <columnIndex>.")
        }
        return .table(
            input: input,
            format: format ?? .csv,
            filter: filter,
            sortColumn: sortColumn,
            descending: descending,
            stats: stats,
            outputDirectory: outputDirectory
        )
    }

    private static func parseDataTableFormat(_ raw: String) -> DataTableFormat? {
        switch raw.lowercased() {
        case "csv":
            .csv
        case "tsv":
            .tsv
        case "json":
            .json
        case "md", "markdown":
            .markdown
        default:
            nil
        }
    }

    private static func parseManifest(_ args: [String]) throws -> CLICommand {
        guard let action = args.first else {
            throw CLIParseError.usage(helpText)
        }
        switch action {
        case "generate":
            return try parseManifestGenerate(Array(args.dropFirst()))
        case "verify":
            return try parseManifestVerify(Array(args.dropFirst()))
        default:
            throw CLIParseError.usage(helpText)
        }
    }

    private static func parseManifestGenerate(_ args: [String]) throws -> CLICommand {
        var folder: String?
        var algorithm: ChecksumManifestAlgorithm?
        var outputDirectory: String?
        var includeJunk = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--algorithm":
                i += 1
                guard i < args.count, algorithm == nil, let parsed = parseManifestAlgorithm(args[i]) else {
                    throw CLIParseError.usage(helpText)
                }
                algorithm = parsed
            case "-o", "--output":
                i += 1
                guard i < args.count, outputDirectory == nil, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                outputDirectory = args[i]
            case "--include-junk":
                includeJunk = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard folder == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                folder = args[i]
            }
            i += 1
        }
        guard let folder else {
            throw CLIParseError.usage(helpText)
        }
        return .manifestGenerate(
            folder: folder,
            algorithm: algorithm ?? .sha256,
            outputDirectory: outputDirectory,
            includeJunk: includeJunk
        )
    }

    private static func parseManifestVerify(_ args: [String]) throws -> CLICommand {
        var folder: String?
        var manifest: String?
        var format: CLIManifestVerifyFormat?
        var includeJunk = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--manifest":
                i += 1
                guard i < args.count, manifest == nil, !args[i].isEmpty, !args[i].hasPrefix("-") else {
                    throw CLIParseError.usage(helpText)
                }
                manifest = args[i]
            case "--format":
                i += 1
                guard i < args.count, format == nil, let parsed = parseManifestVerifyFormat(args[i]) else {
                    throw CLIParseError.usage(helpText)
                }
                format = parsed
            case "--include-junk":
                includeJunk = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.usage("Unknown option: \(args[i])")
                }
                guard folder == nil, !args[i].isEmpty else {
                    throw CLIParseError.usage(helpText)
                }
                folder = args[i]
            }
            i += 1
        }
        guard let folder, let manifest else {
            throw CLIParseError.usage(helpText)
        }
        return .manifestVerify(
            folder: folder,
            manifest: manifest,
            format: format ?? .markdown,
            includeJunk: includeJunk
        )
    }

    private static func parseManifestAlgorithm(_ raw: String) -> ChecksumManifestAlgorithm? {
        switch raw.lowercased() {
        case "sha256", "sha-256":
            .sha256
        case "sha512", "sha-512":
            .sha512
        default:
            nil
        }
    }

    private static func parseManifestVerifyFormat(_ raw: String) -> CLIManifestVerifyFormat? {
        switch raw.lowercased() {
        case "md", "markdown":
            .markdown
        case "csv":
            .csv
        default:
            nil
        }
    }
}

public enum CLIRunner {
    public static func execute(_ command: CLICommand) async throws -> String {
        switch command {
        case .help:
            return CLICommand.usageText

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

        case .pdfMerge(let inputs, let output):
            guard inputs.count >= 2 else {
                throw CLIParseError.usage(CLICommand.usageText)
            }
            let outURL = URL(filePath: output)
            guard !FileManager.default.fileExists(atPath: outURL.path) else {
                throw CLIRunError.outputExists(output)
            }
            let destDir = outURL.deletingLastPathComponent()
            let partialURL = destDir.appending(
                path: ".\(outURL.lastPathComponent).partial-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: partialURL) }
            try PDFProcessor.run(
                inputs: inputs.map { URL(filePath: $0) },
                output: partialURL,
                operation: .merge,
                flattenUnsupported: true)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: outURL)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw CLIRunError.outputExists(output)
            }
            return "Merged \(inputs.count) PDFs into \(output)"

        case .pdfSplit(let input, let every, let outputDirectory):
            guard every >= 1 else {
                throw CLIParseError.usage(CLICommand.usageText)
            }
            let checkURL = URL(filePath: outputDirectory)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: checkURL.path, isDirectory: &isDir), !isDir.boolValue {
                throw CLIRunError.outputExists(outputDirectory)
            }
            let outDirURL = URL(filePath: outputDirectory, directoryHint: .isDirectory)
            let parts = try PDFSplitter.split(
                input: URL(filePath: input),
                outputDirectory: outDirURL,
                mode: .everyNPages(every),
                flattenUnsupported: true)
            let fileWord = parts.count == 1 ? "file" : "files"
            return "Split \(input) into \(parts.count) \(fileWord) in \(outputDirectory)"

        case .pdfTables(let input, let format, let outputDirectory, let forceOCR):
            let inURL = URL(filePath: input)
            guard FileManager.default.fileExists(atPath: inURL.path) else {
                throw CLIRunError.pathNotFound(input)
            }
            if let outputDirectory {
                try ensureDirectoryOrMissing(outputDirectory)
            }
            let options = PDFTableExtractionOptions(mode: forceOCR ? .visionOCR : .auto)
            let report = try await PDFTableExtractor.extract(from: inURL, options: options)
            let rendered = PDFTableExtractor.renderAll(report.tables, format: format)
            if let outputDirectory {
                let outDirURL = URL(filePath: outputDirectory, directoryHint: .isDirectory)
                let baseName = "\(inURL.deletingPathExtension().lastPathComponent)-tables"
                let writtenURL = try PDFTableExtractor.writeExport(
                    rendered,
                    baseName: baseName,
                    format: format,
                    into: outDirURL
                )
                let tableWord = report.tables.count == 1 ? "table" : "tables"
                return "Extracted \(report.tables.count) \(tableWord) to \(writtenURL.path)"
            }
            return rendered

        case .pdfOutline(let input, let detect, let splitDirectory, let includeFrontMatter):
            let inURL = URL(filePath: input)
            guard FileManager.default.fileExists(atPath: inURL.path) else {
                throw CLIRunError.pathNotFound(input)
            }
            let items: [PDFOutlineItem]
            if detect {
                items = try PDFOutlineEditor.autoDetectHeadings(in: inURL)
            } else {
                items = try PDFOutlineEditor.inspect(url: inURL).items
            }
            if let splitDirectory {
                try ensureDirectoryOrMissing(splitDirectory)
                let outDirURL = URL(filePath: splitDirectory, directoryHint: .isDirectory)
                let result = try await PDFOutlineEditor.splitByChapters(
                    from: inURL,
                    items: items,
                    includeFrontMatter: includeFrontMatter,
                    into: outDirURL
                )
                let chapterWord = result.chapterCount == 1 ? "chapter" : "chapters"
                let pageWord = result.totalPagesWritten == 1 ? "page" : "pages"
                let header =
                    "Split \(input) into \(result.chapterCount) \(chapterWord) "
                    + "(\(result.totalPagesWritten) \(pageWord)) in \(splitDirectory):"
                var lines = [header]
                lines.append(contentsOf: result.chapterFiles.map(\.path))
                return lines.joined(separator: "\n")
            }
            guard !items.isEmpty else {
                return "No outline bookmarks found in \(input). Try --detect to scan headings."
            }
            return PDFOutlineEditor.renderMarkdownTOC(items)

        case .cleanAudit(let folder, let json):
            let resolvedURL = URL(filePath: folder).resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolvedURL.path, isDirectory: &isDir) else {
                throw CLIRunError.pathNotFound(folder)
            }
            guard isDir.boolValue else {
                throw CLIRunError.notADirectory(folder)
            }
            let folderURL = URL(filePath: folder, directoryHint: .isDirectory)
            let report = try StorageBreakdownAnalyzer.analyze(folder: folderURL)
            if json {
                return try formatCleanAuditJSON(report)
            }
            return formatCleanAuditText(report)

        case .dev(let operation):
            return try executeDev(operation)

        case .settings(let operation):
            return try executeSettings(operation)

        case .app(let operation, let bundleID):
            return try executeApp(operation, bundleID: bundleID)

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

        case .zipPeek(let archive, let json, let includeJunk):
            let archiveURL = URL(filePath: archive)
            guard FileManager.default.fileExists(atPath: archiveURL.path) else {
                throw CLIRunError.pathNotFound(archive)
            }
            let inspection = try await ArchiveInspectorService.inspectZip(at: archiveURL)
            if json {
                return try formatZipPeekJSON(inspection, includeJunk: includeJunk)
            }
            return formatZipPeekText(inspection, includeJunk: includeJunk)

        case .zipExtract(let archive, let entries, let outputDirectory, let flatten, let includeJunk):
            let archiveURL = URL(filePath: archive)
            guard FileManager.default.fileExists(atPath: archiveURL.path) else {
                throw CLIRunError.pathNotFound(archive)
            }
            try ensureDirectoryOrMissing(outputDirectory)
            let outDirURL = URL(filePath: outputDirectory, directoryHint: .isDirectory)
            let result = try await ArchiveInspectorService.extractEntries(
                Set(entries),
                from: archiveURL,
                into: outDirURL,
                flattenFolders: flatten,
                skipMacOSJunk: !includeJunk
            )
            let fileWord = result.extractedURLs.count == 1 ? "file" : "files"
            let bytesText = result.totalBytesWritten.formatted(.byteCount(style: .file))
            var header =
                "Extracted \(result.extractedURLs.count) \(fileWord) (\(bytesText)) into \(outputDirectory)"
            if result.skippedJunkCount > 0 {
                header += " (skipped \(result.skippedJunkCount) macOS junk)"
            }
            var lines = [header]
            lines.append(contentsOf: result.extractedURLs.map(\.path))
            return lines.joined(separator: "\n")

        case .imageFrame(let inputs, let outputDirectory, let style, let watermark, let tiled, let stripGPS):
            guard !inputs.isEmpty else {
                throw CLIParseError.usage(CLICommand.usageText)
            }
            var inputURLs: [URL] = []
            inputURLs.reserveCapacity(inputs.count)
            for path in inputs {
                let url = URL(filePath: path)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw CLIRunError.pathNotFound(path)
                }
                inputURLs.append(url)
            }
            try ensureDirectoryOrMissing(outputDirectory)
            let trimmedWatermark = watermark?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let placement: ImageWatermarkPlacement =
                trimmedWatermark.isEmpty ? .none : (tiled ? .tiledDiagonal : .bottomRight)
            let options = BatchWatermarkFrameOptions(
                frameStyle: style,
                watermarkPlacement: placement,
                watermarkText: trimmedWatermark,
                stripGPSMetadata: stripGPS
            )
            let outDirURL = URL(filePath: outputDirectory, directoryHint: .isDirectory)
            let result = try await BatchImageWatermarkEngine.processBatch(
                urls: inputURLs,
                options: options,
                into: outDirURL
            )
            let imageWord = result.outputURLs.count == 1 ? "image" : "images"
            let bytesText = result.totalBytes.formatted(.byteCount(style: .file))
            let header =
                "Rendered \(result.outputURLs.count) framed \(imageWord) "
                + "(\(bytesText)) into \(outputDirectory):"
            var lines = [header]
            lines.append(contentsOf: result.outputURLs.map(\.path))
            return lines.joined(separator: "\n")

        case .table(let input, let format, let filter, let sortColumn, let descending, let stats, let outputDirectory):
            let inURL = URL(filePath: input)
            guard FileManager.default.fileExists(atPath: inURL.path) else {
                throw CLIRunError.pathNotFound(input)
            }
            if let outputDirectory {
                try ensureDirectoryOrMissing(outputDirectory)
            }
            let document = try await DataTableStudioService.load(from: inURL)
            if let sortColumn, sortColumn >= document.headers.count {
                throw CLIParseError.usage(
                    "Sort column index \(sortColumn) is out of bounds for \(document.headers.count) columns."
                )
            }
            let direction: DataTableSortDirection = descending ? .descending : .ascending
            let processedRows = DataTableStudioService.filterAndSort(
                rows: document.rows,
                query: filter ?? "",
                sortColumn: sortColumn,
                direction: direction
            )
            if let outputDirectory {
                let outDirURL = URL(filePath: outputDirectory, directoryHint: .isDirectory)
                let baseName = inURL.deletingPathExtension().lastPathComponent
                let writtenURL = try await DataTableStudioService.writeExport(
                    headers: document.headers,
                    rows: processedRows,
                    baseName: baseName,
                    format: format,
                    into: outDirURL
                )
                let rowWord = processedRows.count == 1 ? "row" : "rows"
                let summary = "Exported \(processedRows.count) \(rowWord) to \(writtenURL.path)"
                if stats {
                    let computed = DataTableStudioService.computeColumnStats(
                        headers: document.headers,
                        rows: processedRows
                    )
                    let statsText = formatTableStats(
                        fileName: document.fileName,
                        detectedFormat: document.detectedFormat,
                        rowCount: processedRows.count,
                        stats: computed
                    )
                    return "\(summary)\n\n\(statsText)"
                }
                return summary
            }
            if stats {
                let computed = DataTableStudioService.computeColumnStats(
                    headers: document.headers,
                    rows: processedRows
                )
                return formatTableStats(
                    fileName: document.fileName,
                    detectedFormat: document.detectedFormat,
                    rowCount: processedRows.count,
                    stats: computed
                )
            }
            return DataTableStudioService.render(headers: document.headers, rows: processedRows, format: format)

        case .manifestGenerate(let folder, let algorithm, let outputDirectory, let includeJunk):
            let resolvedURL = URL(filePath: folder).resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolvedURL.path, isDirectory: &isDir) else {
                throw CLIRunError.pathNotFound(folder)
            }
            guard isDir.boolValue else {
                throw CLIRunError.notADirectory(folder)
            }
            if let outputDirectory {
                try ensureDirectoryOrMissing(outputDirectory)
            }
            let folderURL = URL(filePath: folder, directoryHint: .isDirectory)
            let report = try await BatchChecksumManifestService.generateManifest(
                for: folderURL,
                algorithm: algorithm,
                skipMacOSJunk: !includeJunk
            )
            let formatted = BatchChecksumManifestService.formatManifest(report.entries)
            if let outputDirectory {
                let outDirURL = URL(filePath: outputDirectory, directoryHint: .isDirectory)
                let baseName = folderURL.lastPathComponent
                let writtenURL = try await BatchChecksumManifestService.writeManifestFile(
                    formatted,
                    baseName: baseName,
                    algorithm: algorithm,
                    into: outDirURL
                )
                let fileWord = report.fileCount == 1 ? "file" : "files"
                let bytesText = report.totalBytes.formatted(.byteCount(style: .file))
                var summary =
                    "Generated \(algorithm.title) manifest for \(report.fileCount) \(fileWord) "
                    + "(\(bytesText)) at \(writtenURL.path)"
                if report.skippedJunkCount > 0 {
                    summary += " (skipped \(report.skippedJunkCount) macOS junk)"
                }
                return summary
            }
            return formatted

        case .manifestVerify(let folder, let manifest, let format, let includeJunk):
            let resolvedFolder = URL(filePath: folder).resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolvedFolder.path, isDirectory: &isDir) else {
                throw CLIRunError.pathNotFound(folder)
            }
            guard isDir.boolValue else {
                throw CLIRunError.notADirectory(folder)
            }
            let manifestURL = URL(filePath: manifest)
            guard FileManager.default.fileExists(atPath: manifestURL.path) else {
                throw CLIRunError.pathNotFound(manifest)
            }
            let folderURL = URL(filePath: folder, directoryHint: .isDirectory)
            let report = try await BatchChecksumManifestService.verifyFolder(
                folderURL,
                against: manifestURL,
                skipMacOSJunk: !includeJunk
            )
            switch format {
            case .markdown:
                return BatchChecksumManifestService.renderVerificationMarkdown(report)
            case .csv:
                return BatchChecksumManifestService.renderVerificationCSV(report)
            }
        }
    }

    private struct CleanAuditJSONReport: Encodable {
        struct Category: Encodable {
            let id: String
            let title: String
            let fileCount: Int
            let totalBytes: Int64
            let sharePercent: Double
        }

        struct Folder: Encodable {
            let name: String
            let path: String
            let fileCount: Int
            let totalBytes: Int64
        }

        struct File: Encodable {
            let name: String
            let path: String
            let category: String
            let byteSize: Int64
        }

        let folder: String
        let totalBytes: Int64
        let totalFileCount: Int
        let categories: [Category]
        let topFolders: [Folder]
        let largestFiles: [File]
    }

    private static func executeDev(_ operation: CLIDevOperation) throws -> String {
        switch operation {
        case .jsonPretty(let input):
            return try DevTextUtilities.formatJSON(input, pretty: true)
        case .jsonMinify(let input):
            return try DevTextUtilities.formatJSON(input, pretty: false)
        case .base64Encode(let input, let urlSafe):
            return DevTextUtilities.encodeBase64(input, urlSafe: urlSafe)
        case .base64Decode(let input):
            return try DevTextUtilities.decodeBase64(input)
        case .urlEncode(let input):
            return DevTextUtilities.encodeURL(input)
        case .urlDecode(let input):
            return try DevTextUtilities.decodeURL(input)
        case .jwtDecode(let token):
            let decoded = try DevTextUtilities.decodeJWTPayload(token)
            return """
                Header:
                \(decoded.headerJSON)

                Payload:
                \(decoded.payloadJSON)

                Note: \(DevTextUtilities.jwtOfflineDisclaimer)
                """
        case .uuid(let lowercase):
            return DevTextUtilities.generateUUID(lowercase: lowercase)
        }
    }

    public static func executeSettings(
        _ operation: CLISettingsOperation,
        defaults: UserDefaults = .standard,
        appVersion: String = "cli"
    ) throws -> String {
        switch operation {
        case .export(let output):
            let outURL = URL(filePath: output)
            guard !FileManager.default.fileExists(atPath: outURL.path) else {
                throw CLIRunError.outputExists(output)
            }
            let document = SettingsBackupService.exportBackup(from: defaults, appVersion: appVersion)
            let data = try SettingsBackupService.encodeJSON(document)
            let destDir = outURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let partialURL = destDir.appending(
                path: ".\(outURL.lastPathComponent).partial-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: partialURL) }
            try data.write(to: partialURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.posixPermissions: PrivateFileStore.filePermissions],
                ofItemAtPath: partialURL.path)
            do {
                try AtomicOutput.moveWithoutReplacing(partialURL, to: outURL)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw CLIRunError.outputExists(output)
            }
            let keyWord = document.preferences.count == 1 ? "preference" : "preferences"
            return "Exported \(document.preferences.count) \(keyWord) to \(output)"

        case .import(let input):
            let inURL = URL(filePath: input)
            guard FileManager.default.fileExists(atPath: inURL.path) else {
                throw CLIRunError.pathNotFound(input)
            }
            let data = try Data(contentsOf: inURL)
            let document = try SettingsBackupService.decodeJSON(data)
            SettingsBackupService.apply(document, replacingMissing: true, to: defaults)
            let keyWord = document.preferences.count == 1 ? "preference" : "preferences"
            return "Imported \(document.preferences.count) \(keyWord) from \(input)"

        case .reset:
            SettingsBackupService.resetPortablePreferences(in: defaults)
            return "Reset portable preferences to defaults"
        }
    }

    /// Escapes a string literal safely for AppleScript double-quoted strings.
    public static func escapeAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// Resolves the target Mac app bundle identifier from explicit flag, `STUDIO_APP_BUNDLE_ID`, or enclosing `.app`.
    public static func resolveAppBundleID(
        explicit: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        executableURL: URL? = Bundle.main.executableURL
    ) -> String? {
        if let explicit = explicit?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        if let env = environment["STUDIO_APP_BUNDLE_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !env.isEmpty
        {
            return env
        }
        if var cursor = executableURL?.resolvingSymlinksInPath() {
            for _ in 0..<8 {
                if cursor.pathExtension.lowercased() == "app",
                    let bundle = Bundle(url: cursor),
                    let id = bundle.bundleIdentifier,
                    !id.isEmpty
                {
                    return id
                }
                let parent = cursor.deletingLastPathComponent()
                if parent.path == cursor.path { break }
                cursor = parent
            }
        }
        return nil
    }

    /// Builds a safely escaped AppleScript targeting `appBundleID` for a live `CLIAppOperation`.
    public static func buildAppleScript(for operation: CLIAppOperation, appBundleID: String) -> String {
        let target = escapeAppleScript(appBundleID)
        let body: String
        switch operation {
        case .status:
            body = "return status summary"
        case .jobs:
            body = "return list jobs"
        case .pause:
            body = "return pause queue"
        case .resume:
            body = "return resume queue"
        case .enqueue(let paths):
            let items = paths.map { "\"\(escapeAppleScript($0))\"" }.joined(separator: ", ")
            body = "return enqueue files {\(items)}"
        case .runRecipe(let name, let paths):
            let escapedName = escapeAppleScript(name)
            let items = paths.map { "\"\(escapeAppleScript($0))\"" }.joined(separator: ", ")
            body = "return run recipe \"\(escapedName)\" with files {\(items)}"
        }
        return "tell application id \"\(target)\"\n    \(body)\nend tell"
    }

    /// Sends a live AppleEvent command to the running Mac app via `/usr/bin/osascript`.
    public static func executeApp(_ operation: CLIAppOperation, bundleID: String?) throws -> String {
        guard let targetBundleID = resolveAppBundleID(explicit: bundleID) else {
            throw CLIRunError.automationFailed(
                "Could not determine target app bundle ID. Pass --bundle-id <id> or set STUDIO_APP_BUNDLE_ID.")
        }
        let script = buildAppleScript(for: operation, appBundleID: targetBundleID)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()

        let outText = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard process.terminationStatus == 0 else {
            if errText.contains("-1743") || errText.localizedCaseInsensitiveContains("Not authorized") {
                throw CLIRunError.automationDenied(errText)
            }
            throw CLIRunError.automationFailed(errText.isEmpty ? "exit \(process.terminationStatus)" : errText)
        }
        return outText
    }

    private static func formatCleanAuditJSON(_ report: StorageBreakdownReport) throws -> String {
        let payload = CleanAuditJSONReport(
            folder: report.rootURL.standardizedFileURL.path,
            totalBytes: report.totalBytes,
            totalFileCount: report.totalFileCount,
            categories: report.categories.map { bucket in
                CleanAuditJSONReport.Category(
                    id: bucket.category.rawValue,
                    title: bucket.category.title,
                    fileCount: bucket.fileCount,
                    totalBytes: bucket.totalBytes,
                    sharePercent: sharePercent(part: bucket.totalBytes, total: report.totalBytes))
            },
            topFolders: report.topFolders.prefix(5).map { folder in
                CleanAuditJSONReport.Folder(
                    name: folder.name,
                    path: folder.folderURL.standardizedFileURL.path,
                    fileCount: folder.fileCount,
                    totalBytes: folder.totalBytes)
            },
            largestFiles: report.largestFiles.prefix(5).map { file in
                CleanAuditJSONReport.File(
                    name: file.name,
                    path: file.url.standardizedFileURL.path,
                    category: file.category.rawValue,
                    byteSize: file.byteSize)
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(payload)
        return String(decoding: data, as: UTF8.self)
    }

    private static func formatCleanAuditText(_ report: StorageBreakdownReport) -> String {
        let totalSize = report.totalBytes.formatted(.byteCount(style: .file))
        let totalFilesWord = report.totalFileCount == 1 ? "file" : "files"
        var lines: [String] = [
            "Storage Audit: \(report.rootURL.standardizedFileURL.path)",
            "Total: \(totalSize) (\(report.totalFileCount) \(totalFilesWord))",
        ]

        guard report.totalFileCount > 0 else {
            lines.append("")
            lines.append("No files found.")
            return lines.joined(separator: "\n")
        }

        lines.append("")
        lines.append("Categories")
        let categoryRows = report.categories.map { bucket in
            let sizeText = bucket.totalBytes.formatted(.byteCount(style: .file))
            let pctText = formatPercent(sharePercent(part: bucket.totalBytes, total: report.totalBytes))
            let countWord = bucket.fileCount == 1 ? "file" : "files"
            return (
                label: bucket.category.title,
                size: sizeText,
                detail: "\(pctText)  (\(bucket.fileCount) \(countWord))"
            )
        }
        appendAlignedRows(categoryRows, to: &lines)

        let topFolders = Array(report.topFolders.prefix(5))
        lines.append("")
        lines.append("Top 5 Folders")
        if topFolders.isEmpty {
            lines.append("  (none)")
        } else {
            let folderRows = topFolders.enumerated().map { idx, folder in
                let sizeText = folder.totalBytes.formatted(.byteCount(style: .file))
                let countWord = folder.fileCount == 1 ? "file" : "files"
                return (
                    label: "\(idx + 1). \(folder.name)",
                    size: sizeText,
                    detail: "(\(folder.fileCount) \(countWord))"
                )
            }
            appendAlignedRows(folderRows, to: &lines)
        }

        let topFiles = Array(report.largestFiles.prefix(5))
        lines.append("")
        lines.append("Top 5 Largest Files")
        if topFiles.isEmpty {
            lines.append("  (none)")
        } else {
            let fileRows = topFiles.enumerated().map { idx, file in
                let sizeText = file.byteSize.formatted(.byteCount(style: .file))
                return (
                    label: "\(idx + 1). \(file.name)",
                    size: sizeText,
                    detail: "[\(file.category.title)]"
                )
            }
            appendAlignedRows(fileRows, to: &lines)
        }

        return lines.joined(separator: "\n")
    }

    private static func sharePercent(part: Int64, total: Int64) -> Double {
        guard total > 0 else { return 0 }
        return ((Double(part) / Double(total)) * 1000).rounded() / 10
    }

    private static func formatPercent(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        let whole = tenths / 10
        let frac = abs(tenths % 10)
        return padLeft("\(whole).\(frac)%", to: 6)
    }

    private static func appendAlignedRows(
        _ rows: [(label: String, size: String, detail: String)],
        to lines: inout [String]
    ) {
        let labelWidth = rows.map(\.label.count).max() ?? 0
        let sizeWidth = rows.map(\.size.count).max() ?? 0
        for row in rows {
            let paddedLabel = padRight(row.label, to: labelWidth)
            let paddedSize = padLeft(row.size, to: sizeWidth)
            lines.append("  \(paddedLabel)  \(paddedSize)  \(row.detail)")
        }
    }

    private static func padRight(_ text: String, to width: Int) -> String {
        guard text.count < width else { return text }
        return text + String(repeating: " ", count: width - text.count)
    }

    private static func padLeft(_ text: String, to width: Int) -> String {
        guard text.count < width else { return text }
        return String(repeating: " ", count: width - text.count) + text
    }

    private static func ensureDirectoryOrMissing(_ path: String) throws {
        let checkURL = URL(filePath: path)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: checkURL.path, isDirectory: &isDir), !isDir.boolValue {
            throw CLIRunError.outputExists(path)
        }
    }

    private struct ZipPeekJSONReport: Encodable {
        struct Entry: Encodable {
            let path: String
            let fileName: String
            let isDirectory: Bool
            let compressedBytes: Int64
            let uncompressedBytes: Int64
            let compressionRatioPercent: Int
            let compressionMethod: String
            let isMacOSJunk: Bool
        }

        let archive: String
        let archiveByteSize: Int64
        let fileCount: Int
        let directoryCount: Int
        let totalUncompressedBytes: Int64
        let junkCount: Int
        let junkBytes: Int64
        let includeJunk: Bool
        let entries: [Entry]
    }

    private static func formatZipPeekJSON(
        _ inspection: ZipArchiveInspection,
        includeJunk: Bool
    ) throws -> String {
        let visibleEntries =
            includeJunk
            ? inspection.entries
            : inspection.entries.filter { !$0.isMacOSJunk }
        let payload = ZipPeekJSONReport(
            archive: inspection.archiveURL.standardizedFileURL.path,
            archiveByteSize: inspection.archiveByteSize,
            fileCount: inspection.fileCount,
            directoryCount: inspection.directoryCount,
            totalUncompressedBytes: inspection.totalUncompressedBytes,
            junkCount: inspection.junkCount,
            junkBytes: inspection.junkBytes,
            includeJunk: includeJunk,
            entries: visibleEntries.map { entry in
                ZipPeekJSONReport.Entry(
                    path: entry.path,
                    fileName: entry.fileName,
                    isDirectory: entry.isDirectory,
                    compressedBytes: entry.compressedBytes,
                    uncompressedBytes: entry.uncompressedBytes,
                    compressionRatioPercent: entry.compressionRatioPercent,
                    compressionMethod: entry.compressionMethodLabel,
                    isMacOSJunk: entry.isMacOSJunk
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(payload)
        return String(decoding: data, as: UTF8.self)
    }

    private static func formatZipPeekText(
        _ inspection: ZipArchiveInspection,
        includeJunk: Bool
    ) -> String {
        let archiveSize = inspection.archiveByteSize.formatted(.byteCount(style: .file))
        let uncompressedSize = inspection.totalUncompressedBytes.formatted(.byteCount(style: .file))
        let fileWord = inspection.fileCount == 1 ? "file" : "files"
        let folderWord = inspection.directoryCount == 1 ? "folder" : "folders"
        var summary =
            "Files: \(inspection.fileCount) \(fileWord)  "
            + "Folders: \(inspection.directoryCount) \(folderWord)  "
            + "Uncompressed: \(uncompressedSize)  "
            + "macOS Junk: \(inspection.junkCount)"
        if !includeJunk && inspection.junkCount > 0 {
            summary += " (hidden; pass --include-junk to show)"
        }

        var lines: [String] = [
            "Archive: \(inspection.archiveName) (\(archiveSize))",
            summary,
        ]

        let visibleEntries =
            includeJunk
            ? inspection.entries
            : inspection.entries.filter { !$0.isMacOSJunk }

        guard !visibleEntries.isEmpty else {
            lines.append("")
            lines.append("  (no entries)")
            return lines.joined(separator: "\n")
        }

        lines.append("")
        let rows = visibleEntries.map { entry -> (path: String, size: String, compressed: String, detail: String) in
            let sizeText =
                entry.isDirectory
                ? "dir"
                : entry.uncompressedBytes.formatted(.byteCount(style: .file))
            let compText =
                entry.isDirectory
                ? "-"
                : entry.compressedBytes.formatted(.byteCount(style: .file))
            let ratioText = entry.isDirectory ? "-" : "\(entry.compressionRatioPercent)%"
            let junkSuffix = entry.isMacOSJunk ? " [junk]" : ""
            let detail = "\(padLeft(ratioText, to: 4))  \(entry.compressionMethodLabel)\(junkSuffix)"
            return (path: entry.path, size: sizeText, compressed: compText, detail: detail)
        }
        let pathWidth = max("Path".count, rows.map(\.path.count).max() ?? 0)
        let sizeWidth = max("Size".count, rows.map(\.size.count).max() ?? 0)
        let compWidth = max("Packed".count, rows.map(\.compressed.count).max() ?? 0)

        let header =
            "  \(padRight("Path", to: pathWidth))  "
            + "\(padLeft("Size", to: sizeWidth))  "
            + "\(padLeft("Packed", to: compWidth))  "
            + "Save  Method"
        lines.append(header)
        for row in rows {
            let line =
                "  \(padRight(row.path, to: pathWidth))  "
                + "\(padLeft(row.size, to: sizeWidth))  "
                + "\(padLeft(row.compressed, to: compWidth))  "
                + row.detail
            lines.append(line)
        }

        return lines.joined(separator: "\n")
    }

    private static func formatTableStats(
        fileName: String,
        detectedFormat: DataTableFormat,
        rowCount: Int,
        stats: [DataTableColumnStats]
    ) -> String {
        let rowWord = rowCount == 1 ? "row" : "rows"
        let colWord = stats.count == 1 ? "column" : "columns"
        var lines: [String] = [
            "Table: \(fileName) (\(rowCount) \(rowWord), \(stats.count) \(colWord), \(detectedFormat.title))"
        ]
        guard !stats.isEmpty else {
            return lines.joined(separator: "\n")
        }

        struct TableStatRow {
            let index: String
            let name: String
            let kind: String
            let nonEmpty: String
            let unique: String
            let detail: String
        }

        let formattedRows = stats.map { col -> TableStatRow in
            let detail: String
            if let minVal = col.numericMin, let maxVal = col.numericMax,
                let sumVal = col.numericSum, let meanVal = col.numericMean
            {
                let minText = formatStatNumber(minVal)
                let maxText = formatStatNumber(maxVal)
                let sumText = formatStatNumber(sumVal)
                let meanText = formatStatNumber(meanVal)
                detail = "min \(minText), max \(maxText), sum \(sumText), mean \(meanText)"
            } else {
                detail = "-"
            }
            return TableStatRow(
                index: String(col.id),
                name: col.name,
                kind: col.kind.title,
                nonEmpty: String(col.nonEmptyCount),
                unique: String(col.uniqueCount),
                detail: detail
            )
        }

        let idxWidth = max("#".count, formattedRows.map(\.index.count).max() ?? 0)
        let nameWidth = max("Column".count, formattedRows.map(\.name.count).max() ?? 0)
        let kindWidth = max("Type".count, formattedRows.map(\.kind.count).max() ?? 0)
        let nonEmptyWidth = max("Non-Empty".count, formattedRows.map(\.nonEmpty.count).max() ?? 0)
        let uniqueWidth = max("Unique".count, formattedRows.map(\.unique.count).max() ?? 0)

        lines.append("")
        let header =
            "  \(padLeft("#", to: idxWidth))  "
            + "\(padRight("Column", to: nameWidth))  "
            + "\(padRight("Type", to: kindWidth))  "
            + "\(padLeft("Non-Empty", to: nonEmptyWidth))  "
            + "\(padLeft("Unique", to: uniqueWidth))  "
            + "Numeric Summary"
        lines.append(header)
        for row in formattedRows {
            let line =
                "  \(padLeft(row.index, to: idxWidth))  "
                + "\(padRight(row.name, to: nameWidth))  "
                + "\(padRight(row.kind, to: kindWidth))  "
                + "\(padLeft(row.nonEmpty, to: nonEmptyWidth))  "
                + "\(padLeft(row.unique, to: uniqueWidth))  "
                + row.detail
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private static func formatStatNumber(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(format: "%.2f", value)
    }
}
