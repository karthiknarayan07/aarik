import CoreGraphics
import Foundation
import MediaEngine
import PDFKit

/// The interactive AcroForm widget kind detected on a PDF page.
public enum PDFFormFieldKind: Equatable, Hashable, Sendable {
    case text(isMultiline: Bool)
    case checkbox
    case choice(options: [String])
}

/// A typed value read from or written to an interactive PDF form field.
public enum PDFFormFieldValue: Equatable, Hashable, Sendable {
    case text(String)
    case checked(Bool)
    case choice(String)
}

/// Metadata and initial state of one interactive AcroForm field in a PDF document.
public struct PDFFormField: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let fieldName: String
    public let displayLabel: String
    public let pageIndex: Int
    public let kind: PDFFormFieldKind
    public let initialValue: PDFFormFieldValue
    public let isReadOnly: Bool

    public init(
        id: String,
        fieldName: String,
        displayLabel: String,
        pageIndex: Int,
        kind: PDFFormFieldKind,
        initialValue: PDFFormFieldValue,
        isReadOnly: Bool
    ) {
        self.id = id
        self.fieldName = fieldName
        self.displayLabel = displayLabel
        self.pageIndex = pageIndex
        self.kind = kind
        self.initialValue = initialValue
        self.isReadOnly = isReadOnly
    }
}

/// Verified summary of a completed offline PDF form fill operation.
public struct PDFFormFillResult: Equatable, Sendable {
    public let outputURL: URL
    public let pageCount: Int
    public let filledFieldCount: Int
    public let flattened: Bool

    public init(outputURL: URL, pageCount: Int, filledFieldCount: Int, flattened: Bool) {
        self.outputURL = outputURL
        self.pageCount = pageCount
        self.filledFieldCount = filledFieldCount
        self.flattened = flattened
    }
}

/// Errors thrown while inspecting or filling interactive PDF form fields.
public enum PDFFormFillerError: LocalizedError, Equatable, Sendable {
    case unreadablePDF
    case lockedPDF
    case outputExists(String)
    case writeFailed

    public var errorDescription: String? {
        switch self {
        case .unreadablePDF:
            "Could not open this file as a readable PDF."
        case .lockedPDF:
            "This PDF is password-protected. Unlock it first, then fill out its form."
        case .outputExists(let name):
            "“\(name)” already exists and was not overwritten."
        case .writeFailed:
            "Could not write and verify the filled PDF copy."
        }
    }
}

/// Offline AcroForm field inspection, value application, optional flattening, and atomic non-overwriting export.
public enum PDFFormFiller: Sendable {
    /// Inspects every page of a PDF and returns all supported interactive form fields in page and annotation order.
    public static func inspectFields(at url: URL) throws -> [PDFFormField] {
        try inspectDocument(at: url).fields
    }

    static func inspectDocument(at url: URL) throws -> (pageCount: Int, fields: [PDFFormField]) {
        try readCoordinated(url) { readable in
            guard let document = PDFDocument(url: readable) else {
                throw PDFFormFillerError.unreadablePDF
            }
            if document.isLocked {
                throw PDFFormFillerError.lockedPDF
            }
            let pageCount = document.pageCount
            guard pageCount > 0 else {
                throw PDFFormFillerError.unreadablePDF
            }

            var fields: [PDFFormField] = []
            for pageIndex in 0..<pageCount {
                guard let page = document.page(at: pageIndex) else { continue }
                for (annotationIndex, annotation) in page.annotations.enumerated() {
                    if let field = makeField(
                        from: annotation,
                        pageIndex: pageIndex,
                        annotationIndex: annotationIndex
                    ) {
                        fields.append(field)
                    }
                }
            }
            return (pageCount, fields)
        }
    }

    /// Applies `values` (matched by `field.id` or `field.fieldName`) to a copy of `input`, optionally flattens all
    /// pages into static vector/graphics output, verifies the output PDF, and moves it atomically to `output` without
    /// replacing any existing file.
    public static func fill(
        input: URL,
        output: URL,
        values: [String: PDFFormFieldValue],
        flatten: Bool
    ) throws -> PDFFormFillResult {
        if FileManager.default.fileExists(atPath: output.path) {
            throw PDFFormFillerError.outputExists(output.lastPathComponent)
        }

        let outputDirectory = output.deletingLastPathComponent()
        let outAccess = outputDirectory.startAccessingSecurityScopedResource()
        defer { if outAccess { outputDirectory.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let tempURL = outputDirectory.appending(path: ".\(UUID().uuidString).filled.partial.pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let (pageCount, filledFieldCount) = try readCoordinated(input) { readable -> (Int, Int) in
            guard let document = PDFDocument(url: readable) else {
                throw PDFFormFillerError.unreadablePDF
            }
            if document.isLocked {
                throw PDFFormFillerError.lockedPDF
            }
            let pageCount = document.pageCount
            guard pageCount > 0 else {
                throw PDFFormFillerError.unreadablePDF
            }

            var appliedCount = 0
            for pageIndex in 0..<pageCount {
                guard let page = document.page(at: pageIndex) else { continue }
                for (annotationIndex, annotation) in page.annotations.enumerated() {
                    guard
                        let field = makeField(
                            from: annotation,
                            pageIndex: pageIndex,
                            annotationIndex: annotationIndex
                        ),
                        !field.isReadOnly
                    else { continue }

                    let matchedValue =
                        values[field.id] ?? (field.fieldName.isEmpty ? nil : values[field.fieldName])
                    guard let matchedValue else { continue }

                    if apply(value: matchedValue, to: annotation, kind: field.kind) {
                        appliedCount += 1
                    }
                }
            }

            if flatten {
                try writeFlattened(document: document, to: tempURL, scratchDirectory: outputDirectory)
            } else {
                guard document.write(to: tempURL) else {
                    throw PDFFormFillerError.writeFailed
                }
            }

            return (pageCount, appliedCount)
        }

        guard let verified = PDFDocument(url: tempURL), verified.pageCount == pageCount else {
            throw PDFFormFillerError.writeFailed
        }

        do {
            try AtomicOutput.moveWithoutReplacing(tempURL, to: output)
        } catch let posix as POSIXError where posix.code == .EEXIST {
            throw PDFFormFillerError.outputExists(output.lastPathComponent)
        } catch {
            throw PDFFormFillerError.writeFailed
        }

        return PDFFormFillResult(
            outputURL: output,
            pageCount: pageCount,
            filledFieldCount: filledFieldCount,
            flattened: flatten
        )
    }

    /// Saves a filled copy into `outputDirectory` under a sanitized, collision-free name without overwriting anything.
    static func fillToUniqueOutput(
        input: URL,
        outputDirectory: URL,
        values: [String: PDFFormFieldValue],
        flatten: Bool,
        checkpoint: () throws -> Void = { try Task.checkCancellation() }
    ) throws -> PDFFormFillResult {
        let stem = PDFOutputName.sanitizedStem(input.deletingPathExtension().lastPathComponent)
        let suffix = flatten ? "Filled & Flattened" : "Filled"
        let baseName = "\(stem) (\(suffix))"

        for attempt in 1...10_000 {
            try checkpoint()
            let fileName = attempt == 1 ? "\(baseName).pdf" : "\(baseName) \(attempt).pdf"
            let candidate = outputDirectory.appending(path: fileName)
            do {
                return try fill(input: input, output: candidate, values: values, flatten: flatten)
            } catch PDFFormFillerError.outputExists {
                continue
            }
        }
        throw PDFFormFillerError.writeFailed
    }

    /// Formats an AcroForm `fieldName` or widget `caption` into a clean, readable label for form controls.
    public static func humanizeLabel(fieldName: String, caption: String?, fallbackIndex: Int = 0) -> String {
        if let caption {
            let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedCaption.isEmpty {
                return trimmedCaption
            }
        }

        let trimmedName = fieldName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            return "Field \(fallbackIndex + 1)"
        }

        let lastSegment =
            trimmedName
            .split(separator: ".")
            .map { stripBracketIndices(String($0)) }
            .last(where: { !$0.isEmpty }) ?? stripBracketIndices(trimmedName)

        let separated = lastSegment
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")

        let spaced = insertCamelCaseSpaces(in: separated)
        let words = spaced.split(whereSeparator: \.isWhitespace).map { word -> String in
            let text = String(word)
            if text.count > 1 && text == text.uppercased() && text.contains(where: \.isLetter) {
                return text
            }
            guard let first = text.first else { return text }
            return String(first).uppercased() + text.dropFirst()
        }

        let result = words.joined(separator: " ")
        return result.isEmpty ? "Field \(fallbackIndex + 1)" : result
    }

    // MARK: Private Helpers

    private static func makeField(
        from annotation: PDFAnnotation,
        pageIndex: Int,
        annotationIndex: Int
    ) -> PDFFormField? {
        let widgetType = annotation.widgetFieldType
        let isWidgetAnnotation =
            widgetType == .text || widgetType == .button || widgetType == .choice
            || annotation.type == "Widget" || annotation.type == "/Widget"
            || annotation.type == PDFAnnotationSubtype.widget.rawValue
        guard isWidgetAnnotation else { return nil }

        let kind: PDFFormFieldKind
        let initialValue: PDFFormFieldValue

        switch widgetType {
        case .text:
            kind = .text(isMultiline: annotation.isMultiline)
            initialValue = .text(annotation.widgetStringValue ?? "")
        case .button:
            guard annotation.widgetControlType != .pushButtonControl else { return nil }
            kind = .checkbox
            initialValue = .checked(annotation.buttonWidgetState == .onState)
        case .choice:
            let options = (annotation.choices ?? []).filter { !$0.isEmpty }
            kind = .choice(options: options)
            initialValue = .choice(annotation.widgetStringValue ?? "")
        case .signature:
            return nil
        default:
            return nil
        }

        let rawName = (annotation.fieldName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let stableName = rawName.isEmpty ? "field-\(annotationIndex)" : rawName
        let id = "p\(pageIndex):a\(annotationIndex):\(stableName)"
        let label = humanizeLabel(
            fieldName: rawName,
            caption: annotation.caption,
            fallbackIndex: annotationIndex
        )

        return PDFFormField(
            id: id,
            fieldName: rawName,
            displayLabel: label,
            pageIndex: pageIndex,
            kind: kind,
            initialValue: initialValue,
            isReadOnly: annotation.isReadOnly
        )
    }

    private static func apply(
        value: PDFFormFieldValue,
        to annotation: PDFAnnotation,
        kind: PDFFormFieldKind
    ) -> Bool {
        switch (kind, value) {
        case (.text, .text(let text)):
            annotation.widgetStringValue = text
            return true
        case (.text, .choice(let text)):
            annotation.widgetStringValue = text
            return true
        case (.checkbox, .checked(let isChecked)):
            annotation.buttonWidgetState = isChecked ? .onState : .offState
            return true
        case (.choice, .choice(let selected)):
            annotation.widgetStringValue = selected
            return true
        case (.choice, .text(let selected)):
            annotation.widgetStringValue = selected
            return true
        default:
            return false
        }
    }

    private static func writeFlattened(
        document: PDFDocument,
        to destination: URL,
        scratchDirectory: URL
    ) throws {
        let stageURL = scratchDirectory.appending(path: ".\(UUID().uuidString).form-stage.partial.pdf")
        defer { try? FileManager.default.removeItem(at: stageURL) }

        guard
            document.write(to: stageURL),
            let staged = PDFDocument(url: stageURL),
            staged.pageCount == document.pageCount
        else {
            throw PDFFormFillerError.writeFailed
        }

        let auxInfo = PDFMetadataBridge.cgContextAuxiliaryInfo(from: document.documentAttributes)
        var firstMediaBox =
            staged.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        if firstMediaBox.isEmpty {
            firstMediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        }

        let rawFlatURL = scratchDirectory.appending(path: ".\(UUID().uuidString).form-flat.partial.pdf")
        defer { try? FileManager.default.removeItem(at: rawFlatURL) }

        guard let context = CGContext(rawFlatURL as CFURL, mediaBox: &firstMediaBox, auxInfo as CFDictionary?) else {
            throw PDFFormFillerError.writeFailed
        }

        var rotations: [Int] = []
        rotations.reserveCapacity(staged.pageCount)

        for pageIndex in 0..<staged.pageCount {
            guard let page = staged.page(at: pageIndex) else {
                throw PDFFormFillerError.unreadablePDF
            }
            rotations.append(page.rotation)
            var box = page.bounds(for: .mediaBox)
            if box.isEmpty {
                box = CGRect(x: 0, y: 0, width: 612, height: 792)
            }
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size) as CFData
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            page.displaysAnnotations = true
            page.draw(with: .mediaBox, to: context)
            context.endPDFPage()
        }
        context.closePDF()

        guard let flattened = PDFDocument(url: rawFlatURL), flattened.pageCount == staged.pageCount else {
            throw PDFFormFillerError.writeFailed
        }

        if rotations.contains(where: { $0 != 0 }) {
            for index in 0..<rotations.count where rotations[index] != 0 {
                flattened.page(at: index)?.rotation = rotations[index]
            }
            flattened.documentAttributes = document.documentAttributes
            guard flattened.write(to: destination) else {
                throw PDFFormFillerError.writeFailed
            }
        } else {
            do {
                try AtomicOutput.moveWithoutReplacing(rawFlatURL, to: destination)
            } catch {
                throw PDFFormFillerError.writeFailed
            }
        }
    }

    private static func readCoordinated<Value>(_ url: URL, _ body: (URL) throws -> Value) throws -> Value {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PDFFormFillerError.unreadablePDF
        }
        var coordinationError: NSError?
        var outcome: Result<Value, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            outcome = Result { try body(readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let outcome else { throw PDFFormFillerError.unreadablePDF }
        return try outcome.get()
    }

    private static func stripBracketIndices(_ segment: String) -> String {
        var output = ""
        var insideBrackets = false
        for character in segment {
            if character == "[" {
                insideBrackets = true
            } else if character == "]" {
                insideBrackets = false
            } else if !insideBrackets {
                output.append(character)
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func insertCamelCaseSpaces(in text: String) -> String {
        let characters = Array(text)
        guard !characters.isEmpty else { return "" }
        var output = ""
        output.reserveCapacity(characters.count + 4)

        for index in characters.indices {
            let current = characters[index]
            if index > 0 {
                let previous = characters[index - 1]
                let next: Character? = index + 1 < characters.count ? characters[index + 1] : nil
                let lowerToUpper = previous.isLowercase && current.isUppercase
                let acronymToWord = previous.isUppercase && current.isUppercase && (next?.isLowercase == true)
                let letterToDigit = previous.isLetter && current.isNumber
                if lowerToUpper || acronymToWord || letterToDigit {
                    output.append(" ")
                }
            }
            output.append(current)
        }
        return output
    }
}
