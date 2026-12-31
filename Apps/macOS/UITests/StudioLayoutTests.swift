import XCTest

/// Verifies every macOS Settings sidebar category renders interactive controls with non-zero frames inside the window.
///
/// Launches in an isolated `-uiTesting` temp directory so tests never touch the user's real library or settings.
@MainActor
final class StudioLayoutTests: XCTestCase {
    private static let interactiveTypes: Set<XCUIElement.ElementType> = [
        .button,
        .checkBox,
        .popUpButton,
        .textField,
    ]

    private static let fallbackCategoryTitles: [String] = [
        "General",
        "Tools & Modules",
        "Output & Files",
        "Shortcuts & HUDs",
        "Autopilot & Clipboard",
        "Permissions",
        "Backup & Advanced",
    ]

    private var app: XCUIApplication!
    private var tempRoot: URL!

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-layout-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        tempRoot = root

        let application = XCUIApplication()
        application.launchArguments = [
            "-uiTesting", root.path, "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)",
        ]
        app = application
    }

    override func tearDown() async throws {
        if let app, app.state != .notRunning {
            app.terminate()
        }
        app = nil

        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        tempRoot = nil

        try await super.tearDown()
    }

    func testSettingsCategoriesContainVisibleInteractiveControlsWithinWindowBounds() async throws {
        app.launch()
        let mainWindow = app.windows.firstMatch
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 15), "Main window did not appear after launch")

        app.typeKey(",", modifierFlags: .command)
        let settingsWindow = try await waitForSettingsWindow()
        let settledFrame = try await waitForSettledFrame(of: settingsWindow)
        XCTAssertGreaterThan(settledFrame.width, 0, "Settings window width must be positive")
        XCTAssertGreaterThan(settledFrame.height, 0, "Settings window height must be positive")

        let visitedCategories = try await iterateAndAuditCategories(in: settingsWindow)
        XCTAssertGreaterThan(visitedCategories, 0, "Expected at least one visible Settings sidebar category")
    }

    // MARK: - Helpers

    private func waitForSettingsWindow() async throws -> XCUIElement {
        let namedWindow = app.windows["Settings"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if namedWindow.exists {
                return namedWindow
            }
            if app.windows.count > 1 {
                let candidate = app.windows.element(boundBy: app.windows.count - 1)
                if candidate.exists, candidate.outlines.firstMatch.exists || candidate.tables.firstMatch.exists {
                    return candidate
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Settings window did not open after pressing Command-Comma")
        return namedWindow
    }

    private func waitForSettledFrame(of window: XCUIElement, timeout: TimeInterval = 5) async throws -> CGRect {
        let deadline = Date().addingTimeInterval(timeout)
        var previousFrame = CGRect.zero
        var stableReads = 0

        while Date() < deadline {
            let current = window.frame
            if current.width > 0, current.height > 0, current.equalTo(previousFrame) {
                stableReads += 1
                if stableReads >= 2 {
                    return current
                }
            } else {
                previousFrame = current
                stableReads = 0
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        return window.frame
    }

    private func iterateAndAuditCategories(in window: XCUIElement) async throws -> Int {
        let outlineRows = window.outlines.firstMatch.outlineRows
        if outlineRows.count > 0 {
            var audited = 0
            for index in 0..<outlineRows.count {
                let row = outlineRows.element(boundBy: index)
                guard row.exists, row.isHittable else { continue }
                let label = row.staticTexts.firstMatch.exists ? row.staticTexts.firstMatch.label : "Category \(index)"
                row.click()
                let windowFrame = try await waitForSettledFrame(of: window)
                try auditSnapshot(of: window, windowFrame: windowFrame, categoryName: label)
                audited += 1
            }
            if audited > 0 {
                return audited
            }
        }

        var audited = 0
        for title in Self.fallbackCategoryTitles {
            let item = window.staticTexts[title].firstMatch
            guard item.exists, item.isHittable else { continue }
            item.click()
            let windowFrame = try await waitForSettledFrame(of: window)
            try auditSnapshot(of: window, windowFrame: windowFrame, categoryName: title)
            audited += 1
        }
        return audited
    }

    private func auditSnapshot(of window: XCUIElement, windowFrame: CGRect, categoryName: String) throws {
        let snapshot = try window.snapshot()
        let allowedBounds = windowFrame.insetBy(dx: -4, dy: -4)
        var violations: [String] = []
        var interactiveCount = 0

        collectViolations(
            from: snapshot,
            allowedBounds: allowedBounds,
            clipBounds: windowFrame,
            interactiveCount: &interactiveCount,
            violations: &violations
        )

        XCTAssertGreaterThan(
            interactiveCount,
            0,
            "Expected at least one visible interactive control in Settings category '\(categoryName)'"
        )

        if !violations.isEmpty {
            let attachment = XCTAttachment(screenshot: window.screenshot())
            attachment.name = "LayoutFailure-\(categoryName)"
            attachment.lifetime = .keepAlways
            add(attachment)

            XCTFail(
                "Layout violations in Settings category '\(categoryName)' (window \(windowFrame)):\n"
                    + violations.joined(separator: "\n")
            )
        }
    }

    private func collectViolations(
        from element: any XCUIElementSnapshot,
        allowedBounds: CGRect,
        clipBounds: CGRect,
        interactiveCount: inout Int,
        violations: inout [String]
    ) {
        let nextClipBounds: CGRect
        if element.elementType == .scrollView, element.frame.width > 0, element.frame.height > 0 {
            nextClipBounds = clipBounds.intersection(element.frame)
        } else {
            nextClipBounds = clipBounds
        }

        if Self.interactiveTypes.contains(element.elementType) {
            let frame = element.frame
            let isScrolledOffscreen =
                !nextClipBounds.isNull
                && (frame.maxY <= nextClipBounds.minY || frame.minY >= nextClipBounds.maxY)

            if !isScrolledOffscreen {
                interactiveCount += 1
                let descriptor = describe(element)
                if frame.width <= 0 || frame.height <= 0 {
                    violations.append("\(descriptor) has non-positive frame \(frame)")
                } else if !allowedBounds.contains(frame) {
                    violations.append("\(descriptor) frame \(frame) extends outside allowed bounds \(allowedBounds)")
                }
            }
        }

        for child in element.children {
            collectViolations(
                from: child,
                allowedBounds: allowedBounds,
                clipBounds: nextClipBounds,
                interactiveCount: &interactiveCount,
                violations: &violations
            )
        }
    }

    private func describe(_ element: any XCUIElementSnapshot) -> String {
        let name =
            !element.identifier.isEmpty
            ? element.identifier
            : (!element.label.isEmpty ? element.label : element.title)
        return "\(element.elementType.rawValue)[\(name)]"
    }
}
