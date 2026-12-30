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

    /// XCTest reports menus with an icon label as not hittable, although a touch opens them.
    private func openExportMenu() {
        app.buttons["Export"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitFor(app.buttons["Annotated PDF"].firstMatch)
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2), "Opening a menu must not open the keyboard")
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
        openExportMenu()
        capture("Export menu")
        app.buttons["Annotated PDF"].firstMatch.tap()
        // A busy build machine can take long for the first export.
        XCTAssertTrue(app.otherElements["ActivityListView"].firstMatch.waitForExistence(timeout: 60))
        capture("Share sheet")
    }

    /// Turns finger drawing on and opens an empty notebook.
    private func openDrawableNotebook(_ title: String) {
        launchDrawingWithFinger()
        createNotebook(title, using: app.buttons["New notebook"].firstMatch)
        waitFor(element("page-canvas"))
    }

    private func launchDrawingWithFinger() {
        app.launch()
        app.buttons["Settings"].firstMatch.tap()
        let toggle = app.switches["Draw with finger"].firstMatch
        waitFor(toggle)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Home"].firstMatch.tap()
    }

    private func draw(_ from: CGVector, _ to: CGVector) {
        let canvas = element("page-canvas")
        canvas.coordinate(withNormalizedOffset: from).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: to))
    }

    private func closePopover() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        sleep(1)
    }

    func testLayers() {
        openDrawableNotebook("Gear")
        draw(CGVector(dx: 0.1, dy: 0.2), CGVector(dx: 0.6, dy: 0.2))
        app.buttons["Layers"].firstMatch.tap()
        waitFor(element("layer-Handwriting"))
        element("add-layer").tap()
        waitFor(element("layer-Layer 2"))
        XCTAssertTrue(element("layer-Layer 2").isSelected)
        capture("Layers")
        closePopover()
        app.buttons["tool-highlighter"].firstMatch.tap()
        draw(CGVector(dx: 0.1, dy: 0.2), CGVector(dx: 0.6, dy: 0.3))
        capture("Two layers")

        app.buttons["Layers"].firstMatch.tap()
        waitFor(app.buttons["Hide Handwriting"].firstMatch)
        app.buttons["Hide Handwriting"].firstMatch.tap()
        waitFor(app.buttons["Show Handwriting"].firstMatch)
        app.buttons["Lock Layer 2"].firstMatch.tap()
        capture("Layer hidden and locked")
        closePopover()

        waitFor(element("unprotect-layer"))
        let undo = app.buttons["Undo"].firstMatch
        undo.tap() // Lock
        XCTAssertTrue(element("unprotect-layer").waitForNonExistence(timeout: 5))
        undo.tap() // Visibility
        undo.tap() // Highlighter
        undo.tap() // New layer
        XCTAssertTrue(undo.isEnabled, "The first stroke is still there")
        capture("Layers undone")
    }

    /// Lecture on one side, exercises on the other: the workflow the split view is made for.
    func testCutOutQuestionAndSplitView() {
        app.launchArguments.append("-importSamplePDF")
        app.launch()
        waitFor(element("tab-Sample Lecture"))
        app.buttons["Cut out question"].firstMatch.tap()
        waitFor(app.buttons["Cancel"].firstMatch)
        let region = element("region-selection")
        waitFor(region)
        region.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.05))
            .press(forDuration: 0.1, thenDragTo: region.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.2)))
        waitFor(element("clip-add"))
        capture("Cut out sheet")
        element("clip-add").tap()
        // Like the first export, the first write to a new notebook is slow on a busy build machine.
        XCTAssertTrue(element("toast-open-beside").waitForExistence(timeout: 60))
        element("toast-open-beside").tap()
        waitFor(element("pane-Sample Lecture"))
        waitFor(element("pane-Sample Lecture – Exercises"))
        capture("Split view")

        // The toolbar now belongs to the exercises on the right.
        XCTAssertTrue(element("tab-Sample Lecture – Exercises").isSelected)
        element("tool-objects").tap()
        let right = app.descendants(matching: .any).matching(identifier: "page-canvas").allElementsBoundByIndex.max { $0.frame.minX < $1.frame.minX }!
        right.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.08)).tap()
        waitFor(app.buttons["Go to source"].firstMatch)
        capture("Object selected")
        sleep(3)
        capture("Object selected after 3 s")
        app.buttons["Duplicate object"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForEnabled(timeout: 5))
        let selected = element("selected-object")
        selected.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: selected.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 2.5)))
        capture("Object moved")
        sleep(2)
        capture("Object moved after 2 s")
        sleep(8)
        capture("Object moved after 10 s")

        app.buttons["Close Sample Lecture side"].firstMatch.tap()
        XCTAssertTrue(element("pane-Sample Lecture").waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("tab-Sample Lecture – Exercises").isSelected)
    }

    func testSelectionOfInk() {
        openDrawableNotebook("Forces")
        draw(CGVector(dx: 0.1, dy: 0.15), CGVector(dx: 0.6, dy: 0.15))
        draw(CGVector(dx: 0.1, dy: 0.3), CGVector(dx: 0.6, dy: 0.3))
        element("tool-objects").tap()
        let canvas = element("page-canvas")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.15)).tap()
        let selected = element("selected-object")
        waitFor(selected)
        XCTAssertEqual(selected.label, "1 item selected")
        capture("Ink selected")
        app.buttons["Change color"].firstMatch.tap()
        waitFor(app.buttons["Color 3"].firstMatch)
        app.buttons["Color 3"].firstMatch.tap()
        waitFor(app.buttons["Duplicate object"].firstMatch)
        app.buttons["Duplicate object"].firstMatch.tap()
        selected.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45)))
        capture("Ink copied, recolored and moved")
        app.buttons["More for selection"].firstMatch.tap()
        waitFor(app.buttons["Group"].firstMatch)
        app.buttons["Group"].firstMatch.tap()
        app.buttons["More for selection"].firstMatch.tap()
        waitFor(app.buttons["Ungroup"].firstMatch)
        capture("Grouped")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.85)).tap()
        sleep(1)
        element("tool-objects").tap()
        waitFor(app.switches["All layers"].firstMatch)
        capture("Selection filter")
        sleep(2)
        capture("Selection filter after 2 s")
        sleep(8)
        capture("Selection filter after 10 s")
    }

    func testWhiteboard() {
        launchDrawingWithFinger()
        app.buttons["New notebook"].firstMatch.tap()
        let field = element("notebook-title")
        waitFor(field)
        field.tap()
        field.typeText("Board")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Size'")).firstMatch.tap()
        waitFor(app.buttons["Whiteboard"].firstMatch)
        app.buttons["Whiteboard"].firstMatch.tap()
        element("create-notebook").tap()
        waitFor(element("tab-Board"))
        waitFor(element("page-canvas"))
        sleep(2)
        let board = element("notebook-scroll")
        func point(_ x: Double, _ y: Double) -> XCUICoordinate { board.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        point(0.1, 0.2).press(forDuration: 0.05, thenDragTo: point(0.9, 0.2))
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForEnabled(timeout: 5), "The stroke did not reach the undo history")
        for _ in 0..<3 { app.buttons["Zoom out"].firstMatch.tap() }
        sleep(1)
        point(0.1, 0.8).press(forDuration: 0.05, thenDragTo: point(0.9, 0.8))
        sleep(1)
        capture("Whiteboard")
        app.buttons["Close Board"].firstMatch.tap()
        waitFor(element("notebook-Board"))
        element("notebook-Board").tap()
        waitFor(element("page-canvas"))
        sleep(3)
        capture("Whiteboard reopened")
    }

    func testToolbarOnTheRight() {
        app.launch()
        app.buttons["Settings"].firstMatch.tap()
        waitFor(app.buttons["Right"].firstMatch)
        app.buttons["Right"].firstMatch.tap()
        let fountain = app.switches["Fountain pen"].firstMatch
        for _ in 0..<4 where !(fountain.exists && fountain.isHittable) { app.swipeUp() }
        fountain.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(fountain.value as? String, "0")
        capture("Toolbar settings")
        app.buttons["Home"].firstMatch.tap()
        createNotebook("Left-handed", using: app.buttons["New notebook"].firstMatch)
        waitFor(element("tool-ballpoint"))
        XCTAssertFalse(element("tool-fountain").exists)
        XCTAssertGreaterThan(element("tool-ballpoint").frame.minX, app.frame.width * 0.9)
        capture("Toolbar on the right")
    }

    func testVersionHistory() {
        openDrawableNotebook("Notes")
        draw(CGVector(dx: 0.1, dy: 0.2), CGVector(dx: 0.6, dy: 0.2))
        app.buttons["More"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitFor(app.buttons["Version history"].firstMatch)
        app.buttons["Version history"].firstMatch.tap()
        waitFor(app.buttons["Save version…"].firstMatch)
        app.buttons["Save version…"].firstMatch.tap()
        let field = app.alerts.textFields.firstMatch
        waitFor(field)
        field.typeText("Before the exam")
        app.alerts.buttons["Save"].firstMatch.tap()
        waitFor(element("version-manual"))
        waitFor(element("version-automatic"))
        capture("Version history")
        element("version-automatic").tap()
        element("restore-version").tap()
        XCTAssertTrue(element("restore-version").waitForNonExistence(timeout: 10))
        capture("After restoring the empty page")
        XCTAssertFalse(app.buttons["Undo"].firstMatch.isEnabled)
    }

    func testPDFContentsSearchAndBookmarks() {
        app.launchArguments.append("-importSamplePDF")
        app.launch()
        waitFor(element("tab-Sample Lecture"))
        let contents = app.buttons["Contents and bookmarks"].firstMatch
        contents.tap()
        waitFor(app.buttons["Chapter 3, 3"].firstMatch)
        capture("Table of contents")
        app.buttons["Chapter 3, 3"].firstMatch.tap()
        waitFor(app.descendants(matching: .any)["Page 3 of 3"].firstMatch)

        contents.tap()
        app.buttons["Bookmarks"].firstMatch.tap()
        waitFor(element("toggle-bookmark"))
        element("toggle-bookmark").tap()
        waitFor(app.buttons["Page 3, 3"].firstMatch)
        capture("Bookmarks")
        app.buttons["Search"].firstMatch.tap()
        let field = element("pdf-search")
        waitFor(field)
        field.tap()
        field.typeText("page 2")
        waitFor(element("search-hit-0"))
        capture("Search in PDF")
        element("search-hit-0").tap()
        waitFor(app.descendants(matching: .any)["Page 2 of 3"].firstMatch)
        capture("Search result")

        app.buttons["More"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitFor(app.buttons["All pages"].firstMatch)
        app.buttons["All pages"].firstMatch.tap()
        waitFor(element("select-pages"))
        element("select-pages").tap()
        waitFor(app.buttons["Copy to…"].firstMatch)
        capture("Selecting pages")
    }

    /// The whole path of a stroke: touch, PencilKit, undo history, file, reopening.
    func testDrawWithFingerUndoAndReopen() {
        openDrawableNotebook("Sketch")
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertFalse(undo.isEnabled)
        draw(CGVector(dx: 0.2, dy: 0.2), CGVector(dx: 0.7, dy: 0.3))
        XCTAssertTrue(undo.waitForEnabled(timeout: 5), "The stroke did not reach the undo history")
        element("tool-highlighter").tap()
        draw(CGVector(dx: 0.2, dy: 0.35), CGVector(dx: 0.7, dy: 0.35))
        capture("Drawing")
        openExportMenu()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)).tap() // Closes the menu.
        XCTAssertTrue(app.buttons["Annotated PDF"].firstMatch.waitForNonExistence(timeout: 5))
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
