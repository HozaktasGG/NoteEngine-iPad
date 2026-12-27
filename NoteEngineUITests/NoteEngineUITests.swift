import XCTest

/// Runs against an empty temporary workspace (`-uiTesting`). Every test keeps screenshots, which CI
/// uploads, so the look of each build can be checked without a Mac.
final class NoteEngineUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    private func waitFor(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) did not appear", file: file, line: line)
    }

    private func createNotebook(_ title: String, using button: XCUIElement) {
        waitFor(button)
        button.tap()
        let field = element("notebook-title")
        waitFor(field)
        field.tap()
        field.typeText(title)
        element("create-notebook").tap()
        waitFor(element("tab-\(title)"))
    }

    func testCreateNotebookAddPagesAndReopen() {
        app.launch()
        capture("Home, empty")
        createNotebook("Three Phase", using: app.buttons["New notebook"].firstMatch)
        waitFor(element("page-number"))
        element("add-page").tap()
        XCTAssertTrue(app.descendants(matching: .any)["Page 2 of 2"].firstMatch.waitForExistence(timeout: 10))
        capture("Editor")
        app.buttons["Page 1"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Page 1 of 2"].firstMatch.waitForExistence(timeout: 10))

        app.buttons["Close Three Phase"].firstMatch.tap()
        let item = element("notebook-Three Phase")
        waitFor(item)
        capture("Library")
        item.tap()
        waitFor(element("tab-Three Phase"))
    }

    func testChangeToolsAndSwitchTabs() {
        app.launch()
        createNotebook("Math II", using: app.buttons["New notebook"].firstMatch)
        for tool in ["tool-fountain", "tool-highlighter", "tool-eraser", "tool-lasso", "tool-ballpoint"] {
            element(tool).tap()
            XCTAssertTrue(element(tool).isSelected, tool)
        }
        createNotebook("Fluid", using: element("new-notebook"))
        XCTAssertTrue(element("tab-Fluid").isSelected)
        element("tab-Math II").tap()
        XCTAssertTrue(element("tab-Math II").isSelected)
        capture("Tabs")
    }

    func testImportedPDFOpensAndExports() {
        app.launchArguments.append("-importSamplePDF")
        app.launch()
        waitFor(element("tab-Sample Lecture"))
        XCTAssertTrue(app.descendants(matching: .any)["Page 1 of 3"].firstMatch.waitForExistence(timeout: 10))
        capture("PDF")
        app.buttons["Export"].firstMatch.tap()
        app.buttons["Annotated PDF"].firstMatch.tap()
        waitFor(app.otherElements["ActivityListView"].firstMatch)
        capture("Share sheet")
    }

    func testSettingsAndBackupCreation() {
        app.launch()
        createNotebook("Gears", using: app.buttons["New notebook"].firstMatch)
        app.buttons["Settings"].firstMatch.tap()
        let backup = element("create-backup")
        for _ in 0..<4 where !(backup.exists && backup.isHittable) { app.swipeUp() }
        capture("Settings")
        backup.tap()
        // The system "move" dialog appears once the backup file has been written.
        XCTAssertTrue(app.buttons["Move"].firstMatch.waitForExistence(timeout: 20) || app.navigationBars.count > 1)
    }
}
