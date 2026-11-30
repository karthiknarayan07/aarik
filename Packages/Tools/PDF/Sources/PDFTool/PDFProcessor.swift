import Darwin
import Foundation
import PDFKit

public enum PDFOperation: Sendable {
    case protect(String)
    case unlock(String)
    case merge
    case extract(ClosedRange<Int>)
    case rotate(ClosedRange<Int>, Int)
}

public enum PDFError: LocalizedError, Equatable {
    case invalidInput, password, passwordRequirements, permission, unsupported, pages, write, exists
    case verification(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput: "The PDF could not be opened."
        case .password: "The password is incorrect or missing."
        case .passwordRequirements: "Use 1–32 printable ASCII characters for a new password."
        case .permission: "This PDF requires its owner password for this operation."
        case .unsupported: "This PDF contains features that cannot be safely preserved."
        case .pages: "The page range is invalid."
        case .write: "The PDF could not be saved."
        case .exists: "A file already exists at the destination."
        case .verification(let reason): "The saved PDF could not be verified (\(reason))."
        }
    }
}

public enum PDFProcessor {
    public static func run(inputs: [URL], output: URL, operation: PDFOperation) throws {
        try run(inputs: inputs, output: output, operation: operation) { try Task.checkCancellation() }
    }

    static func run(
        inputs: [URL], output: URL, operation: PDFOperation, checkpoint: () throws -> Void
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
            guard PDFStructuralSafety.supportsRewrite(document), document.outlineRoot == nil,
                (0..<document.pageCount).allSatisfy({ document.page(at: $0)?.annotations.isEmpty == true })
            else { throw PDFError.unsupported }
            documents.append(document)
        }
        let result: PDFDocument
        switch operation {
        case .merge, .extract, .unlock:
            result = PDFDocument()
            result.documentAttributes = documents[0].documentAttributes
            let sources: [(PDFDocument, Range<Int>)]
            if case .extract(let range) = operation {
                guard range.lowerBound >= 1, range.upperBound <= documents[0].pageCount else { throw PDFError.pages }
                sources = [(documents[0], (range.lowerBound - 1)..<range.upperBound)]
            } else {
                sources = documents.map { ($0, 0..<$0.pageCount) }
            }
            for (document, range) in sources {
                for index in range {
                    try checkpoint()
                    guard let page = document.page(at: index)?.copy() as? PDFPage else { throw PDFError.invalidInput }
                    result.insert(page, at: result.pageCount)
                }
            }
        default:
            result = documents[0]
        }
        if case .rotate(let range, let degrees) = operation {
            guard range.lowerBound >= 1, range.upperBound <= result.pageCount,
                degrees == 90 || degrees == -90 || degrees == 180
            else { throw PDFError.pages }
            for index in (range.lowerBound - 1)..<range.upperBound {
                try checkpoint()
                guard let page = result.page(at: index) else { throw PDFError.invalidInput }
                page.rotation = (page.rotation + degrees + 360) % 360
            }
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
    }
}

/// Quartz accepts only the first 32 ASCII bytes; never silently change the password the user chose.
enum PDFPasswordPolicy {
    static func isValid(_ password: String) -> Bool {
        (1...32).contains(password.utf8.count) && password.utf8.allSatisfy { (32...126).contains($0) }
    }
}
