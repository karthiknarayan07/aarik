import XCTest

@MainActor
final class PDFCatalogTests: AppTestCase {
    func testPDFToolOpensFromBrowse() {
        launch()
        selectTab("Browse")
        let tool = app.buttons["tool.pdf"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 15), "PDF is missing from Browse")
        tool.tap()
        XCTAssertTrue(app.buttons["Choose PDF"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.secureTextFields["New password"].exists)
        XCTAssertTrue(app.secureTextFields["Confirm password"].exists)
        let create = app.buttons["Create Copy"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        XCTAssertFalse(create.isEnabled)
    }
    private func openPDFTool() {
        launch()
        selectTab("Browse")
        let tool = app.buttons["tool.pdf"].firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 15), "PDF is missing from Browse")
        tool.tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose PDF'")).firstMatch.waitForExistence(
                timeout: 10))
    }

    private func selectAction(_ title: String) {
        let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Action'")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Action picker missing")
        picker.tap()
        let option = app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "Action option \(title) missing")
        option.tap()
    }

    private func openPickerToAppFolder() {
        let choose = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose PDF'")).firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.tap()

        let browse = app.tabBars["DOC.browsingModeTabBar"].buttons["Browse"].firstMatch
        let onMyDevice = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'On My i'")).firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 15) || onMyDevice.exists)
        if browse.exists { browse.tap() }
        if onMyDevice.waitForExistence(timeout: 3) { onMyDevice.tap() }
        let folder = app.cells.matching(NSPredicate(format: "label CONTAINS ' item'")).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 15))
        folder.tap()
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
    }

    private func acknowledgeAndCreateCopyAndDiscard() {
        let acknowledgement = app.switches["I understand the copy may change document features"].firstMatch
        XCTAssertTrue(acknowledgement.waitForExistence(timeout: 10))
        scrollToHittable(acknowledgement)
        acknowledgement.tap()
        if (acknowledgement.value as? String) != "1" {
            acknowledgement.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        let create = app.buttons["Create Copy"].firstMatch
        XCTAssertTrue(create.isEnabled)
        scrollToHittable(create)
        create.tap()
        let share = app.buttons["Share Copy"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 60), "No verified copy was offered")
        XCTAssertTrue(app.buttons["Save…"].firstMatch.exists)
        XCTAssertFalse(create.isEnabled)
        let discard = app.buttons["Discard Copy"].firstMatch
        XCTAssertTrue(discard.exists)
        scrollToHittable(discard)
        discard.tap()
        XCTAssertFalse(share.exists)
    }

    func testLockPDFAndDiscardTemporaryCopy() throws {
        let fixtureName = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE"], "Run scripts/ios-ui-tests.sh to create the fixture")
        openPDFTool()
        pickFixture(fixtureName)

        let password = app.secureTextFields["New password"].firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("test-password")
        let confirmation = app.secureTextFields["Confirm password"].firstMatch
        confirmation.tap()
        confirmation.typeText("test-password")
        acknowledgeAndCreateCopyAndDiscard()
    }

    func testUnlockExtractAndRotatePDFAndDiscardTemporaryCopies() throws {
        let fixtureName = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE"], "Run scripts/ios-ui-tests.sh to create the fixture")
        let lockedName = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_LOCKED_FIXTURE"],
            "Run scripts/ios-ui-tests.sh to create the locked fixture")
        openPDFTool()

        // Unlock
        selectAction("Unlock")
        pickFixture(lockedName)
        let ownerPassword = app.secureTextFields["Owner password"].firstMatch
        XCTAssertTrue(ownerPassword.waitForExistence(timeout: 10))
        ownerPassword.tap()
        ownerPassword.typeText("test-password")
        acknowledgeAndCreateCopyAndDiscard()

        // Extract Pages (page 1...1 from the 2-page fixture)
        selectAction("Extract Pages")
        pickFixture(fixtureName)
        acknowledgeAndCreateCopyAndDiscard()

        // Rotate Pages (page 1...1 by 90° clockwise)
        selectAction("Rotate Pages")
        pickFixture(fixtureName)
        acknowledgeAndCreateCopyAndDiscard()
    }

    func testMergePDFsAndDiscardTemporaryCopy() throws {
        let first = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE"], "Run scripts/ios-ui-tests.sh to create the fixture")
        let second = try XCTUnwrap(
            ProcessInfo.processInfo.environment["UI_PDF_FIXTURE_2"],
            "Run scripts/ios-ui-tests.sh to create the second fixture")
        openPDFTool()
        selectAction("Merge")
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

        XCTAssertTrue(app.staticTexts[first].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts[second].exists)
        acknowledgeAndCreateCopyAndDiscard()
    }

}
