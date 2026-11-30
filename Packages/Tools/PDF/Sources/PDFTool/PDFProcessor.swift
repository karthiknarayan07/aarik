import Darwin
import Foundation
import PDFKit

public enum PDFOperation: Sendable {
    case protect(String)
    case unlock(String)
    case merge
    /// Zero-based page indexes; the copy keeps them in document order, once each.
    case extract(pages: [Int])
    /// Zero-based page index to the extra turn in degrees (a multiple of 90, clockwise). Pages that net no turn
    /// are left alone.
    case rotate([Int: Int])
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
}

public enum PDFError: LocalizedError, Equatable {
    case invalidInput, password, passwordRequirements, permission, pages, write, exists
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
        case .verification(let reason): "The saved PDF could not be verified (\(reason))."
        }
    }
}

public enum PDFProcessor {
    public static func run(
        inputs: [URL], output: URL, operation: PDFOperation, progress: @Sendable (PDFProgress) -> Void = { _ in }
    ) throws {
        try run(inputs: inputs, output: output, operation: operation, progress: progress) {
            try Task.checkCancellation()
        }
    }

    static func run(
        inputs: [URL], output: URL, operation: PDFOperation, progress: @Sendable (PDFProgress) -> Void,
        checkpoint: () throws -> Void
    ) throws {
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
            // Forms, annotations and outlines can be lost or invalidated by a rewrite.
            let unsupported = PDFStructuralSafety.unsupportedFeatures(document)
            guard unsupported.isEmpty else { throw PDFError.unsupported(unsupported) }
            documents.append(document)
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
        case .protect:
            result = documents[0]
            progress(PDFProgress(completed: 0, total: 1))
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
    }
}

/// Quartz accepts only the first 32 ASCII bytes; never silently change the password the user chose.
enum PDFPasswordPolicy {
    static func isValid(_ password: String) -> Bool {
        (1...32).contains(password.utf8.count) && password.utf8.allSatisfy { (32...126).contains($0) }
    }
}
