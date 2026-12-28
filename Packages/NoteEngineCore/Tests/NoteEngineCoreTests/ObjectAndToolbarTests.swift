import XCTest
@testable import NoteEngineCore

final class ObjectAndToolbarTests: WorkspaceTestCase {
    private func object(rotation: Double = 0) -> CanvasObject {
        CanvasObject(type: "test", x: 100, y: 200, width: 80, height: 40, rotation: rotation)
    }

    func testHitTestFollowsRotation() {
        XCTAssertTrue(object().contains(x: 175, y: 220))
        XCTAssertFalse(object().contains(x: 140, y: 255))
        XCTAssertTrue(object(rotation: 90).contains(x: 140, y: 255))
        XCTAssertFalse(object(rotation: 90).contains(x: 175, y: 220))
    }

    func testResizeKeepsProportionsAndOppositeCorner() {
        let larger = object().resized(dragging: .bottomRight, dx: 80, dy: 40)
        XCTAssertEqual([larger.x, larger.y, larger.width, larger.height], [100, 200, 160, 80])
        let fromTopLeft = object().resized(dragging: .topLeft, dx: -80, dy: -40)
        XCTAssertEqual([fromTopLeft.x, fromTopLeft.y, fromTopLeft.width, fromTopLeft.height], [20, 160, 160, 80])
        let tiny = object().resized(dragging: .bottomRight, dx: -500, dy: -500)
        XCTAssertEqual([tiny.x, tiny.y, tiny.width, tiny.height], [100, 200, 48, 24])

        // A straight line does not jump to a larger size when it is touched.
        let line = CanvasObject(type: "selection", x: 0, y: 0, width: 200, height: 4)
        XCTAssertEqual(line.resized(dragging: .bottomRight, dx: 0, dy: 0), line)
        XCTAssertEqual(line.resized(dragging: .bottomRight, dx: -500, dy: 0).width, 24, accuracy: 1e-9)

        // Turned by 90°, the object covers x 120…160, y 180…260. Its own bottom right is on the lower left.
        let turned = object(rotation: 90).resized(dragging: .bottomRight, dx: -40, dy: 80)
        XCTAssertEqual(turned.width, 160, accuracy: 1e-9)
        XCTAssertEqual(turned.height, 80, accuracy: 1e-9)
        XCTAssertEqual(turned.x + turned.width / 2, 120, accuracy: 1e-9)
        XCTAssertEqual(turned.y + turned.height / 2, 260, accuracy: 1e-9)
    }

    func testMovedObjectStaysReachable() {
        let page = PageSize.a4
        let gone = object().moved(dx: 9000, dy: -9000, on: page)
        XCTAssertEqual(gone.x + gone.width / 2, page.width)
        XCTAssertEqual(gone.y + gone.height / 2, 0)
    }

    func testPageFindsTopmostEditableObject() throws {
        var page = Page(size: .a4, background: .paper(Paper()), layers: [Layer(name: "A"), Layer(name: "B")])
        let below = object(), above = object()
        page.layers[0].objects = [below]
        page.layers[1].objects = [above]
        XCTAssertEqual(page.object(atX: 140, y: 220)?.id, above.id)
        page.layers[1].isLocked = true
        XCTAssertEqual(page.object(atX: 140, y: 220)?.id, below.id)
        page.layers[0].isVisible = false
        XCTAssertNil(page.object(atX: 140, y: 220))

        let copy = try XCTUnwrap(page.duplicateObject(below.id))
        XCTAssertEqual(page.layers[0].objects.map(\.id), [below.id, copy])
        XCTAssertEqual(page.object(copy)?.x, 116)
        page.updateObject(copy) { $0.x = 5 }
        XCTAssertEqual(page.object(copy)?.x, 5)
        page.deleteObject(copy)
        XCTAssertNil(page.object(copy))
    }

    func testClipPage() async throws {
        let lecture = try await makePDFNotebook(), exercises = try await makeNotebook("Exercises")
        let source = try await store.readNotebook(lecture.id).document
        XCTAssertEqual(source.sourcePDF?.originalName, "lecture.pdf")
        let file = file("clip.pdf")
        try Data("%PDF clip".utf8).write(to: file)
        let page = source.pages[1].id
        let manifest = try await store.insertPage(
            withClip: file, size: PageSize(width: 1000, height: 300), into: exercises.id, addsBlankPage: true
        ) { asset in
            PDFClip(assetID: asset, sourceNotebookID: lecture.id, sourcePageID: page, sourceTitle: "Lecture", sourcePageNumber: 2)
        }
        XCTAssertEqual(manifest.pageCount, 3)
        let document = try await WorkspaceStore(root: store.root).readNotebook(exercises.id).document
        XCTAssertNil(document.sourcePDF, "A clip does not turn a notebook into a PDF")
        let object = try XCTUnwrap(document.pages[1].layers[0].objects.first)
        let clip = try XCTUnwrap(PDFClip(object))
        XCTAssertEqual(clip.sourcePageID, page)
        XCTAssertEqual(clip.sourcePageNumber, 2)
        XCTAssertEqual(object.width, PageSize.a4.width - 72, accuracy: 1e-9)
        XCTAssertEqual(object.width / object.height, 1000.0 / 300, accuracy: 1e-9)
        let asset = try XCTUnwrap(document.assets.first { $0.id == clip.assetID })
        XCTAssertEqual(try Data(contentsOf: store.assetURL(notebook: exercises.id, asset: asset)), Data("%PDF clip".utf8))
        let versions = try await store.versions(of: exercises.id)
        XCTAssertEqual(versions.first?.pageCount, 1, "The state before can be restored")

        // A copy of the notebook brings the clip along.
        let copy = try await store.duplicateNotebook(exercises.id)
        let copied = try await store.readNotebook(copy.id).document
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.assetURL(notebook: copy.id, asset: try XCTUnwrap(copied.assets.first)).path))
    }

    func testTallClipLeavesRoomToWrite() {
        var document = NotebookDocument(pages: [Page(size: .a4, background: .paper(Paper()))], defaultPaper: Paper(), defaultPageSize: .a4)
        let asset = AssetRecord(fileExtension: "pdf", originalName: "clip")
        let clip = PDFClip(assetID: asset.id, sourceNotebookID: UUID(), sourcePageID: UUID(), sourceTitle: "", sourcePageNumber: 1)
        XCTAssertEqual(document.insertPage(with: clip, asset: asset, size: .a4, at: 0), 0)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertLessThanOrEqual(document.pages[0].layers[0].objects[0].height, PageSize.a4.height * 0.6 + 1e-9)
    }

    func testToolbarLayout() throws {
        var layout = ToolbarLayout()
        layout.setHidden(true, .fountain)
        layout.move(.eraser, to: 0)
        layout.edge = .right
        XCTAssertEqual(layout.visible.prefix(2), [.eraser, .ballpoint])
        XCTAssertFalse(layout.visible.contains(.fountain))
        let decoded = try DocumentCoding.decode(ToolbarLayout.self, from: DocumentCoding.encode(layout))
        XCTAssertEqual(decoded, layout)
        for tool in ToolbarTool.allCases { layout.setHidden(true, tool) }
        XCTAssertEqual(layout.visible.count, 1)

        let other = try DocumentCoding.decode(
            ToolbarLayout.self, from: Data(#"{"order":["lasso","laser","lasso"],"hidden":["laser"],"edge":"bottom"}"#.utf8))
        XCTAssertEqual(other.order.first, .lasso)
        XCTAssertEqual(Set(other.order), Set(ToolbarTool.allCases))
        XCTAssertEqual(other.order.count, ToolbarTool.allCases.count)
        XCTAssertEqual(other.edge, .top)
        // Settings written before this existed
        XCTAssertEqual(try DocumentCoding.decode(AppSettings.self, from: Data("{}".utf8)).toolbar, ToolbarLayout())
    }
}
