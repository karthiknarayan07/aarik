import XCTest

/// The iPhone flow: Browse, PDF overview, one action, choose a file, act, result, Start Over.
@MainActor
final class PDFCatalogTests: AppTestCase {
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func testOverviewListsAllActionsAndEachOpensAnEmptyScreen() {
        launch()
        selectTab("Browse")
        let tool = app.buttons["tool.pdf"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 15), "PDF is missing from Browse")
        tool.tap()
        snap("ios-overview")
        element("pdf.action.merge").tap()
        XCTAssertTrue(app.staticTexts["Choose PDFs"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Choose…"].exists)
        XCTAssertFalse(app.buttons["Merge 2 PDFs"].exists, "no primary button before a file is chosen")
        snap("ios-empty")
        goBackToOverview()
        element("pdf.action.lock").tap()
        XCTAssertTrue(app.staticTexts["Choose a PDF"].waitForExistence(timeout: 10))
        goBackToOverview()

        let actions = [
            "lock", "unlock", "merge", "extract", "rotate", "compress", "ocr", "organize",
            "split", "imagesToPDF", "pdfToImages", "docToPDF", "watermark", "pageNumbers", "sign", "redact",
        ]
        for id in actions {
            let row = element("pdf.action.\(id)")
            scrollToHittable(row)
            XCTAssertTrue(row.waitForExistence(timeout: 10), "\(id) is missing from the overview")
        }
        let compress = element("pdf.action.compress")
        if !compress.isHittable { app.swipeDown() }
        compress.tap()
        XCTAssertTrue(app.staticTexts["Choose a PDF"].waitForExistence(timeout: 10))
    }

    /// Keeps a screenshot with the test results, for a visual check of the screens.
    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openOverview() {
        launch()
        selectTab("Browse")
        let tool = app.buttons["tool.pdf"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 15), "PDF is missing from Browse")
        tool.tap()
        XCTAssertTrue(element("pdf.action.lock").waitForExistence(timeout: 10))
    }

    private func openAction(_ id: String) {
        let row = element("pdf.action.\(id)")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(id) row missing")
        row.tap()
        XCTAssertTrue(app.buttons["Choose…"].waitForExistence(timeout: 10))
    }

    private func goBackToOverview() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(element("pdf.action.lock").waitForExistence(timeout: 10))
    }

    private func openPickerToAppFolder() {
        let choose = app.buttons["Choose…"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.tap()

        // The picker may reopen where it was last left (already inside the app's folder).
        let browse = app.tabBars["DOC.browsingModeTabBar"].buttons["Browse"].firstMatch
        let onMyDevice = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'On My i'")).firstMatch
        let folder = app.cells.matching(NSPredicate(format: "label CONTAINS ' item'")).firstMatch
        let fixture = app.cells.matching(NSPredicate(format: "label CONTAINS 'pdf-ui-'")).firstMatch
        XCTAssertTrue(
            browse.waitForExistence(timeout: 15) || onMyDevice.exists || folder.exists || fixture.exists,
            "The Files picker did not open")
        if fixture.exists { return }
        if browse.exists { browse.tap() }
        if onMyDevice.waitForExistence(timeout: 3) { onMyDevice.tap() }
        if !fixture.exists {
            XCTAssertTrue(folder.waitForExistence(timeout: 15))
            folder.tap()
        }
    }

    private func findFileCell(stem: String) -> XCUIElement {
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS %@", stem)).firstMatch
        if !file.waitForExistence(timeout: 5) {
            // In the iOS 26+ remote picker, switching to List mode and searching On My iPhone surfaces the fixture.
            let pickerBar = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
            let menu = pickerBar.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH 'DOC.itemCollectionMenuButton'")
            ).firstMatch
            if menu.exists, menu.label == "Icons" {
                menu.tap()
                let list = app.buttons["List"].firstMatch
                if list.waitForExistence(timeout: 3) { list.tap() }
            }
            let pickerSearch = pickerBar.searchFields.firstMatch
            if pickerSearch.waitForExistence(timeout: 3) {
                let clear = pickerSearch.buttons["Clear text"].firstMatch
                if clear.exists { clear.tap() }
                pickerSearch.tap()
                pickerSearch.typeText("\(stem)\n")
                let localScope = app.segmentedControls["scopeBar"].buttons["On My iPhone"].firstMatch
                if localScope.waitForExistence(timeout: 2), !localScope.isSelected { localScope.tap() }
                let suggestion = app.tables["DOCItemCollectionViewSearchSuggestionsTableViewIdentifier"].cells
                    .firstMatch
                if suggestion.waitForExistence(timeout: 2) { suggestion.tap() }
            }
        }
        if !file.waitForExistence(timeout: 15) { dump("pdf picker without \(stem)") }
        XCTAssertTrue(file.exists, "The generated PDF fixture isn't in Files")
        return file
    }

    private func pickFixture(_ fixtureName: String) {
        openPickerToAppFolder()
        let fixtureStem = (fixtureName as NSString).deletingPathExtension
        findFileCell(stem: fixtureStem).tap()
        let open = app.buttons["Open"].firstMatch
        if open.waitForExistence(timeout: 3), open.isEnabled { open.tap() }
        XCTAssertTrue(app.staticTexts[fixtureName].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Replace…"].waitForExistence(timeout: 10))
    }

    /// Taps the prominent button (answering the one-time "About PDF Copies" sheet if it comes), waits for the result
    /// card, checks what it offers and starts over.
    private func runAndStartOver(_ title: String) {
        let primary = app.buttons[title].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 10), "\(title) is missing")
        XCTAssertTrue(primary.isEnabled, "\(title) should be enabled")
        primary.tap()
        let proceed = app.buttons["Continue"].firstMatch
        if proceed.waitForExistence(timeout: 3) { proceed.tap() }
        let save = app.buttons["Save…"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 60), "No verified copy was offered")
        snap("ios-result-\(title)")
        XCTAssertTrue(app.buttons["Share"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Quick Look"].firstMatch.exists)
        XCTAssertFalse(primary.exists, "the result card replaces the prominent button")
        let startOver = app.buttons["Start Over"].firstMatch
        XCTAssertTrue(startOver.exists)
        startOver.tap()
        XCTAssertTrue(app.buttons["Choose…"].waitForExistence(timeout: 10))
        XCTAssertFalse(save.exists)
    }

    func testLockPDFThenStartOver() throws {
        let fixtureName = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE"], "Run scripts/ios-ui-tests.sh to create the fixture")
        openOverview()
        openAction("lock")
        pickFixture(fixtureName)
        let primary = app.buttons["Lock PDF"].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 10))
        XCTAssertFalse(primary.isEnabled)
        let password = app.secureTextFields["New Password"].firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("test-password")
        let confirmation = app.secureTextFields["Confirm"].firstMatch
        confirmation.tap()
        confirmation.typeText("test-password\n")
        runAndStartOver("Lock PDF")
    }

    func testUnlockExtractAndRotateThenStartOver() throws {
        let fixtureName = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE"], "Run scripts/ios-ui-tests.sh to create the fixture")
        let lockedName = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_LOCKED_FIXTURE"],
            "Run scripts/ios-ui-tests.sh to create the locked fixture")
        openOverview()

        openAction("unlock")
        pickFixture(lockedName)
        let password = app.secureTextFields["Password"].firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("test-password\n")
        runAndStartOver("Unlock PDF")
        goBackToOverview()

        openAction("extract")
        pickFixture(fixtureName)
        XCTAssertFalse(app.buttons["Extract 0 Pages"].isEnabled)
        let first = element("pdf.page.1")
        XCTAssertTrue(first.waitForExistence(timeout: 15), "page thumbnails are missing")
        first.tap()
        XCTAssertTrue(app.staticTexts["1 of 2 pages selected"].waitForExistence(timeout: 5))
        snap("ios-extract")
        runAndStartOver("Extract 1 Page")
        goBackToOverview()

        openAction("rotate")
        pickFixture(fixtureName)
        element("pdf.page.1").tap()
        app.buttons["Rotate Right"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 of 2 pages selected · 1 turned"].waitForExistence(timeout: 5))
        runAndStartOver("Rotate 1 Page")
    }

    func testMergePDFsThenStartOver() throws {
        let first = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE"], "Run scripts/ios-ui-tests.sh to create the fixture")
        let second = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE_2"],
            "Run scripts/ios-ui-tests.sh to create the second fixture")
        openOverview()
        openAction("merge")
        openPickerToAppFolder()

        let firstStem = (first as NSString).deletingPathExtension
        let secondStem = (second as NSString).deletingPathExtension
        let firstCell = app.cells.matching(NSPredicate(format: "label CONTAINS %@", firstStem)).firstMatch
        let secondCell = app.cells.matching(NSPredicate(format: "label CONTAINS %@", secondStem)).firstMatch
        if !firstCell.waitForExistence(timeout: 5) || !secondCell.waitForExistence(timeout: 5) {
            _ = findFileCell(stem: "pdf-ui-fixture")
        }
        XCTAssertTrue(firstCell.waitForExistence(timeout: 15), "First merge fixture missing")
        XCTAssertTrue(secondCell.waitForExistence(timeout: 15), "Second merge fixture missing")
        scrollToHittable(firstCell)
        firstCell.tap()
        scrollToHittable(secondCell)
        secondCell.tap()
        let open = app.buttons["Open"].firstMatch
        if !open.waitForExistence(timeout: 5) || !open.isEnabled { dump("merge picker before Open") }
        XCTAssertTrue(open.exists, "Open button missing in multi-select picker")
        XCTAssertTrue(open.isEnabled, "Open button disabled after selecting two PDFs")
        open.tap()

        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", first)).firstMatch
                .waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", second)).firstMatch.exists)
        runAndStartOver("Merge 2 PDFs")
    }
}
