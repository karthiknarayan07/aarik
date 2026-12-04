import Darwin
import Foundation
import PDFKit

public struct PDFPagePlan: Sendable, Equatable, Hashable {
    public let sourceIndex: Int
    public let rotation: Int

    public init(sourceIndex: Int, rotation: Int = 0) {
        self.sourceIndex = sourceIndex
        self.rotation = rotation
    }
}

public enum PDFOperation: Sendable {
    case protect(String)
    case unlock(String)
    case merge
    /// Zero-based page indexes; the copy keeps them in document order, once each.
    case extract(pages: [Int])
    /// Zero-based page index to the extra turn in degrees (a multiple of 90, clockwise). Pages that net no turn
    /// are left alone.
    case rotate([Int: Int])
    case compress(PDFCompressOptions)
    case ocr(PDFOCRAccuracy)
    /// Ordered sequence of pages to keep, each with an optional clockwise extra turn in degrees (multiple of 90).
    case organize([PDFPagePlan])
    case watermark(PDFWatermarkOptions)
    case pageNumbers(PDFPageNumberOptions)
    case sign(PDFSignOptions)
    case redact(PDFRedactionOptions)
}

/// Additional outputs returned by PDF operations (recognized text for OCR, original size for compression).
public struct PDFProcessorOutcome: Sendable, Equatable {
    public let extractedText: String?

    public init(extractedText: String? = nil) {
        self.extractedText = extractedText
    }
}

/// How far a run has come, in whole units (pages copied or rotated; one unit for a lock).
public struct PDFProgress: Sendable, Equatable {
    public let completed: Int
    public let total: Int
    public init(completed: Int, total: Int) {
        self.completed = completed
        self.total = total
    }
}

extension PDFOperation {
    /// The pages to copy, sorted and without repeats; out-of-range or empty sets are refused.
    static func normalizedPages(_ pages: [Int], pageCount: Int) throws -> [Int] {
        let unique = Array(Set(pages)).sorted()
        guard let first = unique.first, let last = unique.last, first >= 0, last < pageCount else {
            throw PDFError.pages
        }
        return unique
    }

    /// The turns that change a page, as degrees in 90...270, keyed by page index.
    static func normalizedTurns(_ turns: [Int: Int], pageCount: Int) throws -> [Int: Int] {
        var result: [Int: Int] = [:]
        for (index, degrees) in turns {
            guard (0..<pageCount).contains(index), degrees % 90 == 0 else { throw PDFError.pages }
            let net = ((degrees % 360) + 360) % 360
            if net != 0 { result[index] = net }
        }
        guard !result.isEmpty else { throw PDFError.pages }
        return result
    }

    static func normalizedPlan(_ plan: [PDFPagePlan], pageCount: Int) throws -> [PDFPagePlan] {
        guard !plan.isEmpty else { throw PDFError.pages }
        return try plan.map { entry in
            guard (0..<pageCount).contains(entry.sourceIndex), entry.rotation % 90 == 0 else {
                throw PDFError.pages
            }
            let net = ((entry.rotation % 360) + 360) % 360
            return PDFPagePlan(sourceIndex: entry.sourceIndex, rotation: net)
        }
    }
}

public enum PDFError: LocalizedError, Equatable {
    case invalidInput, password, passwordRequirements, permission, pages, write, exists, alreadySmall
    case targetSizeUnreachable(limitBytes: Int64, actualBytes: Int64)
    case unsupported([PDFFeature])
    case verification(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput: "The PDF could not be opened."
        case .password: "The password is incorrect or missing."
        case .passwordRequirements: "Use 1–32 printable ASCII characters for a new password."
        case .permission: "This PDF requires its owner password for this operation."
        case .unsupported(let features):
            "This PDF has \(PDFFeature.sentence(features)) that a copy could lose, so no copy was made."
        case .pages: "The page range is invalid."
        case .write: "The PDF could not be saved."
        case .exists: "A file already exists at the destination."
        case .alreadySmall: "This PDF is already smaller than a compressed copy would be."
        case .targetSizeUnreachable(let limitBytes, let actualBytes):
            "Could not shrink under \(limitBytes.formatted(.byteCount(style: .file))) (smallest reached \(actualBytes.formatted(.byteCount(style: .file))))."
        case .verification(let reason): "The saved PDF could not be verified (\(reason))."
        }
    }
}

public enum PDFProcessor {
    public static func run(
        inputs: [URL],
        output: URL,
        operation: PDFOperation,
        flattenUnsupported: Bool = false,
        progress: @Sendable (PDFProgress) -> Void = { _ in }
    ) throws {
        _ = try runWithOutcome(
            inputs: inputs, output: output, operation: operation, flattenUnsupported: flattenUnsupported,
            progress: progress
        ) {
            try Task.checkCancellation()
        }
    }

    @discardableResult
    public static func runWithOutcome(
        inputs: [URL],
        output: URL,
        operation: PDFOperation,
        flattenUnsupported: Bool = false,
        progress: @Sendable (PDFProgress) -> Void = { _ in }
    ) throws -> PDFProcessorOutcome {
        try runWithOutcome(
            inputs: inputs, output: output, operation: operation, flattenUnsupported: flattenUnsupported,
            progress: progress
        ) {
            try Task.checkCancellation()
        }
    }

    static func run(
        inputs: [URL],
        output: URL,
        operation: PDFOperation,
        flattenUnsupported: Bool = false,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
        _ = try runWithOutcome(
            inputs: inputs, output: output, operation: operation, flattenUnsupported: flattenUnsupported,
            progress: progress, checkpoint: checkpoint)
    }

    @discardableResult
    static func runWithOutcome(
        inputs: [URL],
        output: URL,
        operation: PDFOperation,
        flattenUnsupported: Bool = false,
        progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws -> PDFProcessorOutcome {
        try checkpoint()
        if case .protect(let password) = operation, !PDFPasswordPolicy.isValid(password) {
            throw PDFError.passwordRequirements
        }
        if case .merge = operation {
            guard inputs.count >= 2 else { throw PDFError.invalidInput }
        } else {
            guard inputs.count == 1 else { throw PDFError.invalidInput }
        }
        var documents: [PDFDocument] = []
        for url in inputs {
            try checkpoint()
            guard let document = PDFDocument(url: url) else { throw PDFError.invalidInput }
            if case .unlock = operation, !document.isEncrypted { throw PDFError.invalidInput }
            if case .unlock(let password) = operation {
                guard document.unlock(withPassword: password) else { throw PDFError.password }
            } else if document.isLocked {
                throw PDFError.password
            }
            if document.isEncrypted && document.permissionsStatus != .owner {
                throw PDFError.permission
            }
            guard document.pageCount > 0 else { throw PDFError.invalidInput }
            // Forms, annotations and outlines can be lost or invalidated by a rewrite unless explicitly flattened.
            let unsupported = PDFStructuralSafety.unsupportedFeatures(document)
            if !unsupported.isEmpty {
                if flattenUnsupported {
                    documents.append(try PDFFlattener.flatten(document, checkpoint: checkpoint))
                    continue
                }
                throw PDFError.unsupported(unsupported)
            }
            documents.append(document)
        }

        switch operation {
        case .compress(let options):
            let sourceSize = Int64((try? inputs[0].resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            try PDFCompressor.compress(
                document: documents[0], sourceByteSize: sourceSize, output: output, options: options,
                progress: progress, checkpoint: checkpoint)
            return PDFProcessorOutcome()
        case .ocr(let accuracy):
            let text = try PDFOCRProcessor.run(
                document: documents[0], output: output, accuracy: accuracy, progress: progress,
                checkpoint: checkpoint)
            return PDFProcessorOutcome(extractedText: text)
        case .watermark(let options):
            try PDFWatermarker.apply(
                document: documents[0], output: output, options: options, progress: progress,
                checkpoint: checkpoint)
            return PDFProcessorOutcome()
        case .pageNumbers(let options):
            try PDFPageNumberer.apply(
                document: documents[0], output: output, options: options, progress: progress,
                checkpoint: checkpoint)
            return PDFProcessorOutcome()
        case .sign(let options):
            try PDFSigner.apply(
                document: documents[0], output: output, options: options, progress: progress,
                checkpoint: checkpoint)
            return PDFProcessorOutcome()
        case .redact(let options):
            try PDFRedactor.redact(
                document: documents[0], output: output, options: options, progress: progress,
                checkpoint: checkpoint)
            return PDFProcessorOutcome()
        default:
            break
        }

        let result: PDFDocument
        switch operation {
        case .merge, .extract, .unlock:
            result = PDFDocument()
            result.documentAttributes = documents[0].documentAttributes
            let sources: [(PDFDocument, [Int])]
            if case .extract(let pages) = operation {
                sources = [(documents[0], try PDFOperation.normalizedPages(pages, pageCount: documents[0].pageCount))]
            } else {
                sources = documents.map { ($0, Array(0..<$0.pageCount)) }
            }
            let total = sources.reduce(0) { $0 + $1.1.count }
            var done = 0
            progress(PDFProgress(completed: 0, total: total))
            for (document, indexes) in sources {
                for index in indexes {
                    try checkpoint()
                    guard let page = document.page(at: index)?.copy() as? PDFPage else { throw PDFError.invalidInput }
                    result.insert(page, at: result.pageCount)
                    done += 1
                    progress(PDFProgress(completed: done, total: total))
                }
            }
        case .rotate(let requested):
            result = documents[0]
            let turns = try PDFOperation.normalizedTurns(requested, pageCount: result.pageCount)
            var done = 0
            progress(PDFProgress(completed: 0, total: turns.count))
            for (index, degrees) in turns.sorted(by: { $0.key < $1.key }) {
                try checkpoint()
                guard let page = result.page(at: index) else { throw PDFError.invalidInput }
                page.rotation = (page.rotation + degrees) % 360
                done += 1
                progress(PDFProgress(completed: done, total: turns.count))
            }
        case .organize(let requestedPlan):
            let source = documents[0]
            let plan = try PDFOperation.normalizedPlan(requestedPlan, pageCount: source.pageCount)
            result = PDFDocument()
            result.documentAttributes = source.documentAttributes
            progress(PDFProgress(completed: 0, total: plan.count))
            for (position, entry) in plan.enumerated() {
                try checkpoint()
                guard let page = source.page(at: entry.sourceIndex)?.copy() as? PDFPage else {
                    throw PDFError.invalidInput
                }
                if entry.rotation != 0 {
                    page.rotation = (page.rotation + entry.rotation) % 360
                }
                result.insert(page, at: result.pageCount)
                progress(PDFProgress(completed: position + 1, total: plan.count))
            }
        case .protect:
            result = documents[0]
            progress(PDFProgress(completed: 0, total: 1))
        case .compress, .ocr, .watermark, .pageNumbers, .sign, .redact:
            preconditionFailure("Handled above")
        }
        var options: [PDFDocumentWriteOption: Any] = [:]
        if case .protect(let password) = operation {
            options = [.userPasswordOption: password, .ownerPasswordOption: password]
        }
        let partial = output.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: partial) }
        try checkpoint()
        guard result.write(to: partial, withOptions: options) else { throw PDFError.write }
        try checkpoint()
        guard let check = PDFDocument(url: partial) else { throw PDFError.verification("unreadable output") }
        if case .protect(let password) = operation {
            guard check.isEncrypted, check.isLocked, check.unlock(withPassword: password) else {
                throw PDFError.verification("encryption")
            }
        } else if check.isEncrypted {
            throw PDFError.verification("encryption")
        }
        if let reason = PDFVerification.mismatch(result, check) { throw PDFError.verification(reason) }
        try checkpoint()
        guard link(partial.path, output.path) == 0 else {
            throw errno == EEXIST ? PDFError.exists : PDFError.write
        }
        if case .protect = operation { progress(PDFProgress(completed: 1, total: 1)) }
        return PDFProcessorOutcome()
    }
}

/// Quartz accepts only the first 32 ASCII bytes; never silently change the password the user chose.
enum PDFPasswordPolicy {
    static func isValid(_ password: String) -> Bool {
        (1...32).contains(password.utf8.count) && password.utf8.allSatisfy { (32...126).contains($0) }
    }
}
