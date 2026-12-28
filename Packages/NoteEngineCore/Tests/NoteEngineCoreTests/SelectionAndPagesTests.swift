import XCTest
@testable import NoteEngineCore

final class SelectionAndPagesTests: WorkspaceTestCase {
    func testLassoWithConcaveShape() {
        // A "U": the notch in the middle is outside.
        let shape = [(0, 0), (10, 0), (10, 10), (7, 10), (7, 3), (3, 3), (3, 10), (0, 10)].map { CGPoint(x: $0.0, y: $0.1) }
        XCTAssertTrue(SelectionGeometry.polygon(shape, contains: CGPoint(x: 1, y: 8)))
        XCTAssertFalse(SelectionGeometry.polygon(shape, contains: CGPoint(x: 5, y: 8)))
        XCTAssertFalse(SelectionGeometry.polygon([CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 5)], contains: CGPoint(x: 1, y: 1)))
        let square = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10)]
        XCTAssertTrue(SelectionGeometry.isMostlyInside([CGPoint(x: 5, y: 5), CGPoint(x: 20, y: 5)], square))
        XCTAssertFalse(SelectionGeometry.isMostlyInside([CGPoint(x: 5, y: 5), CGPoint(x: 20, y: 5), CGPoint(x: 30, y: 5)], square))
        XCTAssertFalse(SelectionGeometry.isMostlyInside([], square))
    }

    func testAlignAndDistribute() {
        let frames = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 50, y: 5, width: 20, height: 10), CGRect(x: 20, y: 30, width: 10, height: 10)]
        XCTAssertEqual(SelectionGeometry.offsets(aligning: frames, .right).map(\.width), [60, 0, 40])
        XCTAssertEqual(SelectionGeometry.offsets(aligning: frames, .top).map(\.height), [0, -5, -30])
        // 0…10, gap, 10 wide, gap, 50…70: gaps of 15.
        XCTAssertEqual(SelectionGeometry.offsets(distributing: frames, horizontally: true).map(\.width), [0, 0, 5])
        XCTAssertEqual(SelectionGeometry.offsets(distributing: Array(frames.prefix(2)), horizontally: true).map(\.width), [0, 0])
        XCTAssertTrue(SelectionGeometry.offsets(aligning: [], .left).isEmpty)
    }

    func testBoundingBoxAndScaling() {
        let turned = CanvasObject(type: "a", x: 100, y: 200, width: 80, height: 40, rotation: 90)
        XCTAssertEqual(turned.boundingBox.minX, 120, accuracy: 1e-9)
        XCTAssertEqual(turned.boundingBox.height, 80, accuracy: 1e-9)
        let scaled = turned.scaled(by: 2, about: CGPoint(x: 100, y: 200))
        XCTAssertEqual([scaled.x, scaled.y, scaled.width, scaled.height], [100, 200, 160, 80])
    }

    func testGroupsKeepUnknownChildrenAndAssets() throws {
        let image = UUID(), ink = UUID()
        var unknown = CanvasObject(type: "futureThing", x: 1, y: 2, width: 3, height: 4)
        unknown.payload = .object(["value": .number(1.5)])
        let children = [CanvasObject(type: ImageObject.objectType, x: 0, y: 0, width: 10, height: 10, payload: ImageObject(assetID: image).payload), unknown]
        let inner = ObjectGroup(width: 10, height: 10, children: children, inkAssetID: nil)
        let outer = ObjectGroup(
            width: 50.5, height: 20, children: [CanvasObject(type: ObjectGroup.objectType, x: 0, y: 0, width: 10, height: 10, payload: inner.payload)],
            inkAssetID: ink)
        let object = CanvasObject(type: ObjectGroup.objectType, x: 5, y: 5, width: 101, height: 40, payload: outer.payload)
        let stored = try DocumentCoding.decode(CanvasObject.self, from: DocumentCoding.encode(object))
        XCTAssertEqual(stored.assetIDs, [image, ink])
        let decoded = try XCTUnwrap(ObjectGroup(stored))
        XCTAssertEqual(decoded, outer)
        XCTAssertEqual(ObjectGroup(decoded.children[0])?.children[1], unknown)

        let copy = try XCTUnwrap(ObjectGroup(stored.withFreshIDs()))
        XCTAssertNotEqual(copy.children[0].id, outer.children[0].id)
        XCTAssertEqual(copy.inkAssetID, ink)
    }

    func testCopyPagesBringsInkAndSharesAssets() async throws {
        let lecture = try await makePDFNotebook(), target = try await makeNotebook("Summary")
        let source = try await store.openNotebook(lecture.id).document
        let layer = source.pages[1].activeLayerID
        try await store.save(notebook: lecture.id, document: nil, ink: [layer: Data("note".utf8)])

        for _ in 0..<2 { _ = try await store.copyPages([source.pages[1].id], of: lecture.id, into: target.id) }
        let result = try await store.openNotebook(target.id).document
        XCTAssertEqual(result.pages.count, 3)
        XCTAssertEqual(result.assets.count, 1, "The PDF is stored once")
        for page in result.pages.dropFirst() {
            XCTAssertNotEqual(page.activeLayerID, layer)
            let ink = try await store.readInk(notebook: target.id, layer: page.activeLayerID)
            XCTAssertEqual(ink, Data("note".utf8))
        }
        // The copy does not depend on the original.
        try await store.moveToTrash(lecture.id)
        try await store.purge(lecture.id)
        XCTAssertEqual(try Data(contentsOf: store.assetURL(notebook: target.id, asset: result.assets[0])), Data("%PDF-1.4 fake body".utf8))
    }

    func testExtractPagesIntoNewNotebook() async throws {
        let lecture = try await makePDFNotebook()
        let source = try await store.readNotebook(lecture.id).document
        let extracted = try await store.createNotebook(title: "Page 2", folderID: nil, copying: [source.pages[1].id], of: lecture.id)
        XCTAssertEqual(extracted.kind, .pdf)
        let document = try await store.readNotebook(extracted.id).document
        XCTAssertEqual(document.pages.map(\.background), [source.pages[1].background])
        XCTAssertEqual(extracted.pageCount, 1)
        await assertThrows { try await self.store.createNotebook(title: "", folderID: nil, copying: [UUID()], of: lecture.id) }
        let count = try await store.loadLibrary().notebooks.count
        XCTAssertEqual(count, 2)
    }

    func testCustomTemplates() async throws {
        let pdf = file("form.pdf")
        try Data("%PDF form".utf8).write(to: pdf)
        let template = CustomTemplate(name: "Lab form", size: .a3)
        try await store.addTemplate(template, file: pdf)
        let notebook = try await store.createNotebook(title: "Lab", folderID: nil, template: template, paper: Paper())
        XCTAssertEqual(notebook.kind, .notebook)
        var document = try await store.readNotebook(notebook.id).document
        XCTAssertNil(document.sourcePDF, "A template is paper, not the subject of the notebook")
        XCTAssertEqual(document.insertBlankPage(at: 1).background, document.pages[0].background)
        XCTAssertEqual(document.insertBlankPage(at: 2, size: .a4).background, .paper(document.defaultPaper))

        _ = try await store.createBackup(at: file("b.noteenginebackup"), appVersion: "1")
        try await store.renameTemplate(template, to: "Form")
        let renamed = try await store.templates()
        XCTAssertEqual(renamed.map(\.name), ["Form"])
        try await store.deleteTemplate(template.id)
        let deleted = try await store.templates()
        XCTAssertTrue(deleted.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.assetURL(notebook: notebook.id, asset: document.assets[0]).path))

        let other = try WorkspaceStore(root: file("Other"))
        _ = try await other.restoreBackup(from: file("b.noteenginebackup"), mode: .merge)
        let restored = try await other.templates()
        XCTAssertEqual(restored, [template])
        XCTAssertEqual(try Data(contentsOf: other.templateURL(template.id)), Data("%PDF form".utf8))
    }

    func testInkAssets() async throws {
        let notebook = try await makeNotebook()
        let asset = try await store.addInkAsset(Data("strokes".utf8), to: notebook.id)
        let url = store.assetURL(notebook: notebook.id, asset: asset)
        XCTAssertEqual(try WorkspaceStore.readInkAsset(at: url), Data("strokes".utf8))
        try Data("junk".utf8).write(to: url)
        XCTAssertThrowsError(try WorkspaceStore.readInkAsset(at: url))
    }

    func testBoard() {
        var document = NotebookDocument(
            pages: [Page(size: .board, background: .paper(Paper(template: .dotted)))], defaultPaper: Paper(template: .dotted), defaultPageSize: .board)
        XCTAssertTrue(document.isBoard && PageSize.board.isValid)
        document.insertBlankPage(at: 1)
        XCTAssertTrue(document.pages[1].size.isBoard)
    }
}
