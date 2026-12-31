import AppCore
import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import PDFTool

struct PDFFormFillerTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "PDFFormFillerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeBlankPDF(at url: URL, pageCount: Int) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<pageCount {
            var pageBox = box
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size)
            ]
            context.beginPDFPage(pageInfo as CFDictionary)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private func makeMultiPageFormPDF(at url: URL) throws {
        let baseURL = url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).base.pdf")
        defer { try? FileManager.default.removeItem(at: baseURL) }
        try makeBlankPDF(at: baseURL, pageCount: 2)

        let document = try #require(PDFDocument(url: baseURL))
        let pageOne = try #require(document.page(at: 0))
        let pageTwo = try #require(document.page(at: 1))

        let fullName = PDFAnnotation(
            bounds: CGRect(x: 72, y: 680, width: 240, height: 26),
            forType: .widget,
            withProperties: nil
        )
        fullName.widgetFieldType = .text
        fullName.fieldName = "full_name"
        fullName.widgetStringValue = "Initial Name"
        fullName.isMultiline = false
        pageOne.addAnnotation(fullName)

        let address = PDFAnnotation(
            bounds: CGRect(x: 72, y: 580, width: 280, height: 72),
            forType: .widget,
            withProperties: nil
        )
        address.widgetFieldType = .text
        address.fieldName = "shippingAddress"
        address.widgetStringValue = ""
        address.isMultiline = true
        pageOne.addAnnotation(address)

        let agree = PDFAnnotation(
            bounds: CGRect(x: 72, y: 520, width: 20, height: 20),
            forType: .widget,
            withProperties: nil
        )
        agree.widgetFieldType = .button
        agree.widgetControlType = .checkBoxControl
        agree.fieldName = "agree_terms"
        agree.buttonWidgetState = .offState
        pageOne.addAnnotation(agree)

        let formCode = PDFAnnotation(
            bounds: CGRect(x: 72, y: 470, width: 120, height: 24),
            forType: .widget,
            withProperties: nil
        )
        formCode.widgetFieldType = .text
        formCode.fieldName = "form_code"
        formCode.widgetStringValue = "W-9"
        formCode.isReadOnly = true
        pageOne.addAnnotation(formCode)

        let delivery = PDFAnnotation(
            bounds: CGRect(x: 72, y: 680, width: 200, height: 26),
            forType: .widget,
            withProperties: nil
        )
        delivery.widgetFieldType = .choice
        delivery.fieldName = "delivery_method"
        delivery.choices = ["Standard", "Express", "Overnight"]
        delivery.widgetStringValue = "Standard"
        pageTwo.addAnnotation(delivery)

        let subscribe = PDFAnnotation(
            bounds: CGRect(x: 72, y: 620, width: 20, height: 20),
            forType: .widget,
            withProperties: nil
        )
        subscribe.widgetFieldType = .button
        subscribe.widgetControlType = .checkBoxControl
        subscribe.fieldName = "subscribe_updates"
        subscribe.buttonWidgetState = .onState
        pageTwo.addAnnotation(subscribe)

        #expect(document.write(to: url))
    }

    // MARK: Inspection

    @Test func inspectFieldsDetectsTextCheckboxChoiceAndReadOnlyAcrossPages() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "Application.pdf")
        try makeMultiPageFormPDF(at: input)

        let fields = try PDFFormFiller.inspectFields(at: input)
        #expect(fields.count == 6)
        #expect(Set(fields.map(\.id)).count == 6)
        #expect(fields.map(\.pageIndex) == [0, 0, 0, 0, 1, 1])
        #expect(
            fields.map(\.fieldName) == [
                "full_name",
                "shippingAddress",
                "agree_terms",
                "form_code",
                "delivery_method",
                "subscribe_updates",
            ]
        )
        #expect(
            fields.map(\.displayLabel) == [
                "Full Name",
                "Shipping Address",
                "Agree Terms",
                "Form Code",
                "Delivery Method",
                "Subscribe Updates",
            ]
        )

        #expect(fields[0].kind == .text(isMultiline: false))
        #expect(fields[0].initialValue == .text("Initial Name"))
        #expect(!fields[0].isReadOnly)

        #expect(fields[1].kind == .text(isMultiline: true))
        #expect(fields[1].initialValue == .text(""))
        #expect(!fields[1].isReadOnly)

        #expect(fields[2].kind == .checkbox)
        #expect(fields[2].initialValue == .checked(false))
        #expect(!fields[2].isReadOnly)

        #expect(fields[3].kind == .text(isMultiline: false))
        #expect(fields[3].initialValue == .text("W-9"))
        #expect(fields[3].isReadOnly)

        #expect(fields[4].kind == .choice(options: ["Standard", "Express", "Overnight"]))
        #expect(fields[4].initialValue == .choice("Standard"))
        #expect(!fields[4].isReadOnly)

        #expect(fields[5].kind == .checkbox)
        #expect(fields[5].initialValue == .checked(true))
        #expect(!fields[5].isReadOnly)
    }

    // MARK: Filling (Editable)

    @Test func fillNonFlattenedPersistsValuesOnReloadAndKeepsOriginalUntouched() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "Intake.pdf")
        let output = dir.appending(path: "Intake-Filled.pdf")
        try makeMultiPageFormPDF(at: input)

        let originalFields = try PDFFormFiller.inspectFields(at: input)
        let values: [String: PDFFormFieldValue] = [
            originalFields[0].id: .text("Jane Doe"),
            "shippingAddress": .text("123 Main St\nApt 4B"),
            originalFields[2].id: .checked(true),
            "form_code": .text("TAMPERED"),
            "delivery_method": .choice("Overnight"),
            originalFields[5].id: .checked(false),
        ]

        let result = try PDFFormFiller.fill(
            input: input,
            output: output,
            values: values,
            flatten: false
        )

        #expect(result.outputURL == output)
        #expect(result.pageCount == 2)
        #expect(result.filledFieldCount == 5)
        #expect(!result.flattened)

        let reloaded = try PDFFormFiller.inspectFields(at: output)
        #expect(reloaded.count == 6)
        #expect(reloaded[0].initialValue == .text("Jane Doe"))
        #expect(reloaded[1].initialValue == .text("123 Main St\nApt 4B"))
        #expect(reloaded[2].initialValue == .checked(true))
        #expect(reloaded[3].initialValue == .text("W-9"))
        #expect(reloaded[4].initialValue == .choice("Overnight"))
        #expect(reloaded[5].initialValue == .checked(false))

        let inputAfter = try PDFFormFiller.inspectFields(at: input)
        #expect(inputAfter[0].initialValue == .text("Initial Name"))
        #expect(inputAfter[2].initialValue == .checked(false))
        #expect(inputAfter[4].initialValue == .choice("Standard"))
    }

    // MARK: Filling (Flattened)

    @Test func fillFlattenedRemovesInteractiveWidgetsWhilePreservingPageCount() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "Agreement.pdf")
        let output = dir.appending(path: "Agreement-Flattened.pdf")
        try makeMultiPageFormPDF(at: input)

        let values: [String: PDFFormFieldValue] = [
            "full_name": .text("Alex Rivera"),
            "shippingAddress": .text("42 Elm Street"),
            "agree_terms": .checked(true),
            "delivery_method": .choice("Express"),
            "subscribe_updates": .checked(false),
        ]

        let result = try PDFFormFiller.fill(
            input: input,
            output: output,
            values: values,
            flatten: true
        )

        #expect(result.outputURL == output)
        #expect(result.pageCount == 2)
        #expect(result.filledFieldCount == 5)
        #expect(result.flattened)

        let flattenedDoc = try #require(PDFDocument(url: output))
        #expect(flattenedDoc.pageCount == 2)

        let remainingFields = try PDFFormFiller.inspectFields(at: output)
        #expect(remainingFields.isEmpty)

        for index in 0..<flattenedDoc.pageCount {
            let page = try #require(flattenedDoc.page(at: index))
            let hasWidgets = page.annotations.contains { annotation in
                annotation.widgetFieldType == .text || annotation.widgetFieldType == .button
                    || annotation.widgetFieldType == .choice
            }
            #expect(!hasWidgets)
        }
    }

    // MARK: Safety & Error Paths

    @Test func fillRefusesToOverwriteExistingOutputFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "Form.pdf")
        let existing = dir.appending(path: "Existing.pdf")
        try makeMultiPageFormPDF(at: input)
        let sentinel = Data("do-not-overwrite".utf8)
        try sentinel.write(to: existing)

        #expect(throws: PDFFormFillerError.outputExists("Existing.pdf")) {
            _ = try PDFFormFiller.fill(
                input: input,
                output: existing,
                values: ["full_name": .text("Test")],
                flatten: false
            )
        }
        #expect(try Data(contentsOf: existing) == sentinel)
    }

    @Test func inspectFieldsHandlesFormlessAndUnreadablePDFs() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let plain = dir.appending(path: "Plain.pdf")
        try makeBlankPDF(at: plain, pageCount: 1)
        #expect(try PDFFormFiller.inspectFields(at: plain).isEmpty)

        let missing = dir.appending(path: "Missing.pdf")
        #expect(throws: PDFFormFillerError.unreadablePDF) {
            _ = try PDFFormFiller.inspectFields(at: missing)
        }

        let corrupt = dir.appending(path: "Corrupt.pdf")
        try Data("not a pdf".utf8).write(to: corrupt)
        #expect(throws: PDFFormFillerError.unreadablePDF) {
            _ = try PDFFormFiller.inspectFields(at: corrupt)
        }
    }

    @Test func humanizeLabelFormatsAcroFormPathsCamelCaseAndCaptions() {
        #expect(
            PDFFormFiller.humanizeLabel(fieldName: "form1[0].Page1[0].first_name[0]", caption: nil) == "First Name"
        )
        #expect(PDFFormFiller.humanizeLabel(fieldName: "billingAddress", caption: nil) == "Billing Address")
        #expect(PDFFormFiller.humanizeLabel(fieldName: "PDFTitle", caption: nil) == "PDF Title")
        #expect(PDFFormFiller.humanizeLabel(fieldName: "chk_1", caption: "Accept Policy") == "Accept Policy")
        #expect(PDFFormFiller.humanizeLabel(fieldName: "", caption: nil, fallbackIndex: 2) == "Field 3")
    }

    // MARK: ViewModel Integration

    @MainActor
    @Test func viewModelLoadsEditsResetsAndSavesWithRecentOutputsAndRelaunchGate() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appending(path: "Form.pdf")
        let outDir = dir.appending(path: "Exports", directoryHint: .isDirectory)
        try makeMultiPageFormPDF(at: input)

        let suiteName = "PDFFormFillerTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let gate = RelaunchGate()
        let recent = RecentOutputsStore(defaults: defaults)
        let workspace = PDFWorkspace(relaunchGate: gate, defaults: defaults, recentOutputs: recent)
        let model = workspace.formFillerModel

        workspace.receive(PDFServiceRequest(action: .fillForm, urls: [input]))
        for _ in 0..<200 where model.isLoading {
            try? await Task.sleep(for: .milliseconds(20))
        }

        #expect(model.pageCount == 2)
        #expect(model.fields.count == 6)
        #expect(!model.showsSearchBar)
        #expect(model.filteredPageGroups.map(\.pageIndex) == [0, 1])
        #expect(!model.hasChanges)

        let nameField = try #require(model.fields.first)
        model.setValue(.text("Updated User"), for: nameField)
        #expect(model.hasChanges)
        #expect(model.textValue(for: nameField) == "Updated User")

        model.resetValues()
        #expect(!model.hasChanges)
        #expect(model.textValue(for: nameField) == "Initial Name")

        model.setValue(.text("Final User"), for: nameField)
        model.flattenOutput = true
        model.saveFilledPDF(to: outDir)
        for _ in 0..<200 where model.isSaving {
            try? await Task.sleep(for: .milliseconds(20))
        }

        let saved = try #require(model.saveResult)
        #expect(saved.result.flattened)
        #expect(saved.result.pageCount == 2)
        #expect(FileManager.default.fileExists(atPath: saved.result.outputURL.path))
        #expect(try PDFFormFiller.inspectFields(at: saved.result.outputURL).isEmpty)
        #expect(!gate.hasIndependentWork)
        #expect(recent.entries.first?.actionTitle == "Fill PDF Form")
        #expect(recent.entries.first?.outputURLs == [saved.result.outputURL])

        await workspace.cancelAllAndWait()
    }
}
