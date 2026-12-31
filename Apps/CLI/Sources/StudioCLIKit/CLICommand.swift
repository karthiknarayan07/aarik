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

public enum CLICommand: Equatable, Sendable {
    case help
    case shrink(input: String, output: String, shortSide: Int?, h264: Bool, targetMB: Double?)
    case pdfCompress(input: String, output: String, preset: PDFCompressionPreset, targetMB: Double?)
    case pdfOCR(input: String, output: String)
    case pdfMerge(inputs: [String], output: String)
    case pdfSplit(input: String, every: Int, outputDirectory: String)
    case cleanAudit(folder: String, json: Bool)
    case dev(CLIDevOperation)
    case settings(CLISettingsOperation)
    case app(CLIAppOperation, bundleID: String?)
    case scrub(input: String, output: String)
    case transcribe(input: String, format: TranscriptExportFormat)
    case checksum(input: String, expected: String?)
    case zip(inputs: [String], output: String)

    public static let usageText = """
        usage:
          studiocli shrink <in> <out> [--short-side N] [--h264] [--target-mb N]
          studiocli pdf compress <in> <out> [--preset smaller|balanced|high] [--target-mb N]
          studiocli pdf ocr <in> <out>
          studiocli pdf merge <in1.pdf> <in2.pdf> […] -o <out.pdf>
          studiocli pdf split <in.pdf> --every <N> -o <outputDir>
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

            case "merge":
                return try parsePDFMerge(Array(args.dropFirst(2)))

            case "split":
                return try parsePDFSplit(Array(args.dropFirst(2)))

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
            guard args.count >= 3 else { throw CLIParseError.usage(helpText) }
            let inputs = Array(args[1..<(args.count - 1)])
            let output = args[args.count - 1]
            return .zip(inputs: inputs, output: output)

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
}
