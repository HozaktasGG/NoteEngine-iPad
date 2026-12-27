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
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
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
        capture("New notebook")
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
        let export = app.buttons["Export"].firstMatch
        export.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitFor(app.buttons["Annotated PDF"].firstMatch)
        capture("Export menu")
        app.buttons["Annotated PDF"].firstMatch.tap()
        waitFor(app.otherElements["ActivityListView"].firstMatch)
        capture("Share sheet")
    }

    /// The whole path of a stroke: touch, PencilKit, undo history, file, reopening.
    func testDrawWithFingerUndoAndReopen() {
        app.launch()
        app.buttons["Settings"].firstMatch.tap()
        let toggle = app.switches["Draw with finger"].firstMatch
        waitFor(toggle)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Home"].firstMatch.tap()
        createNotebook("Sketch", using: app.buttons["New notebook"].firstMatch)

        let undo = app.buttons["Undo"].firstMatch
        XCTAssertFalse(undo.isEnabled)
        let canvas = element("page-canvas")
        waitFor(canvas)
        func draw(_ from: CGVector, _ to: CGVector) {
            canvas.coordinate(withNormalizedOffset: from).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: to))
        }
        draw(CGVector(dx: 0.2, dy: 0.2), CGVector(dx: 0.7, dy: 0.3))
        XCTAssertTrue(undo.waitForEnabled(timeout: 5), "The stroke did not reach the undo history")
        element("tool-highlighter").tap()
        draw(CGVector(dx: 0.2, dy: 0.35), CGVector(dx: 0.7, dy: 0.35))
        capture("Drawing")
        undo.tap()
        undo.tap()
        XCTAssertFalse(undo.isEnabled)
        app.buttons["Redo"].firstMatch.tap()
        capture("Drawing after undo and redo")

        app.buttons["Close Sketch"].firstMatch.tap()
        let item = element("notebook-Sketch")
        waitFor(item)
        capture("Library with thumbnail")
        item.tap()
        waitFor(element("page-canvas"))
        capture("Drawing reopened")
    }

    private func probeMenu(_ button: String, _ note: String) {
        waitFor(app.buttons[button].firstMatch)
        sleep(2)
        app.buttons[button].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(3)
        print("DIAG \(note): keyboards=\(app.keyboards.count) menuItems=\(app.buttons["Annotated PDF"].exists)/\(app.buttons["Select"].exists)")
    }

    func testProbeEditor() {
        app.launchArguments.append("-importSamplePDF")
        app.launch()
        probeMenu("Export", "editor, first responder")
    }

    func testProbeEditorWithoutFirstResponder() {
        app.launchArguments += ["-importSamplePDF", "-noFirstResponder"]
        app.launch()
        probeMenu("Export", "editor, no first responder")
    }

    func testProbeLibrary() {
        app.launch()
        app.buttons["My Notes"].firstMatch.tap()
        probeMenu("Sort and view options", "library")
    }

    func testPortraitLayout() {
        app.launch()
        createNotebook("Portrait", using: app.buttons["New notebook"].firstMatch)
        XCUIDevice.shared.orientation = .portrait
        waitFor(app.buttons["Show sidebar"].firstMatch)
        XCTAssertGreaterThan(element("page-canvas").frame.width, app.frame.width * 0.9, "The page should fill the new width")
        capture("Portrait")
        app.buttons["Show sidebar"].firstMatch.tap()
        waitFor(app.buttons["Settings"].firstMatch)
        capture("Portrait with sidebar")
    }

    func testSettingsAndBackupCreation() {
        app.launch()
        createNotebook("Gears", using: app.buttons["New notebook"].firstMatch)
        app.buttons["Settings"].firstMatch.tap()
        app.buttons["Light"].firstMatch.tap()
        capture("Settings, light")
        app.buttons["My Notes"].firstMatch.tap()
        waitFor(element("page-canvas"))
        capture("Editor, light")
        app.buttons["Settings"].firstMatch.tap()
        let backup = element("create-backup")
        for _ in 0..<4 where !(backup.exists && backup.isHittable) { app.swipeUp() }
        capture("Settings")
        backup.tap()
        // The system "move" dialog appears once the backup file has been written.
        XCTAssertTrue(app.buttons["Move"].firstMatch.waitForExistence(timeout: 20) || app.navigationBars.count > 1)
    }
}

private extension XCUIElement {
    func waitForEnabled(timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
