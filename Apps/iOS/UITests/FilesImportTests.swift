import XCTest

@MainActor
final class FilesImportTests: AppTestCase {
    /// Files import goes through the system document picker (it runs in its own process but shows in the app's UI
    /// hierarchy). `scripts/ios-ui-tests.sh` puts `files-fixture.mov` in the app's Documents folder, which the picker
    /// lists under On My iPhone, in a folder named after the app.
    func testImportFromFilesAddsTheVideoToLocalFiles() throws {
        launch(autoStart: false)
        open("Files")
        let add = app.buttons["Add Files…"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()

        // iPhone shows a Recents/Browse tab bar; iPad shows the locations sidebar directly.
        // The picker has its own tab bar; the app's own Browse tab is also in the hierarchy, so scope to the picker's.
        let browse = app.tabBars["DOC.browsingModeTabBar"].buttons["Browse"].firstMatch
        let onMyDevice = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'On My i'")).firstMatch
        if !(browse.waitForExistence(timeout: 15) || onMyDevice.exists) { dump("document picker") }
        XCTAssertTrue(browse.exists || onMyDevice.exists, "the document picker didn't open")
        if browse.exists { browse.tap() }

        // Browse opens on the locations list the first time and in the last folder after that.
        if onMyDevice.waitForExistence(timeout: 3) { onMyDevice.tap() }
        // The device's only folder is the app's own.
        let folder = app.cells.matching(NSPredicate(format: "label CONTAINS ' item'")).firstMatch
        if !folder.waitForExistence(timeout: 15) { dump("files picker without the app folder") }
        XCTAssertTrue(folder.exists, "no app folder under On My iPhone")
        folder.tap()

        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'files-fixture'")).firstMatch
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
                pickerSearch.tap()
                pickerSearch.typeText("files-fixture\n")
                let localScope = app.segmentedControls["scopeBar"].buttons["On My iPhone"].firstMatch
                if localScope.waitForExistence(timeout: 2), !localScope.isSelected { localScope.tap() }
                let suggestion = app.tables["DOCItemCollectionViewSearchSuggestionsTableViewIdentifier"].cells
                    .firstMatch
                if suggestion.waitForExistence(timeout: 2) { suggestion.tap() }
            }
        }
        XCTAssertTrue(file.waitForExistence(timeout: 15), "files-fixture isn't in the folder")
        file.tap()
        let open = app.buttons["Open"].firstMatch
        if open.waitForExistence(timeout: 3), open.isEnabled { open.tap() }

        XCTAssertTrue(
            tile(named: AppTestCase.filesFixture).waitForExistence(timeout: 30),
            "the imported video isn't in Files")
    }
}
