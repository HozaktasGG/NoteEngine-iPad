import XCTest
@testable import NoteEngineCore

final class DocumentEditingTests: XCTestCase {
    private func document(_ count: Int) -> NotebookDocument {
        NotebookDocument(
            pages: (0..<count).map { _ in Page(size: .a4, background: .paper(Paper())) },
            defaultPaper: Paper(template: .engineering), defaultPageSize: .a4)
    }

    func testInsertMoveDelete() {
        var doc = document(3)
        let ids = doc.pages.map(\.id)
        let added = doc.insertBlankPage(at: 1)
        XCTAssertEqual(doc.pages.map(\.id), [ids[0], added.id, ids[1], ids[2]])
        XCTAssertEqual(added.background, .paper(Paper(template: .engineering)))
        doc.movePage(ids[0], to: 3)
        XCTAssertEqual(doc.pages.map(\.id), [added.id, ids[1], ids[2], ids[0]])
        doc.movePage(ids[0], to: 0)
        XCTAssertEqual(doc.pages.first?.id, ids[0])
        doc.movePage(ids[1], to: 99)
        XCTAssertEqual(doc.pages.last?.id, ids[1])
        doc.deletePages([added.id, ids[0]])
        XCTAssertEqual(doc.pages.map(\.id), [ids[2], ids[1]])
    }

    func testDeletingEveryPageLeavesABlankOne() {
        var doc = document(2)
        let old = Set(doc.pages.map(\.id))
        doc.deletePages(old)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertFalse(old.contains(doc.pages[0].id))
    }

    func testDuplicateUsesFreshIDsAndKeepsActiveLayer() throws {
        var doc = document(1)
        doc.pages[0].layers = [Layer(name: "A", objects: [CanvasObject(type: "text", x: 0, y: 0, width: 1, height: 1)]), Layer(name: "B")]
        doc.pages[0].activeLayerID = doc.pages[0].layers[0].id
        let result = try XCTUnwrap(doc.duplicatePage(doc.pages[0].id))
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages[1], result.page)
        XCTAssertEqual(result.layers.map(\.source), doc.pages[0].layers.map(\.id))
        XCTAssertEqual(result.layers.map(\.copy), doc.pages[1].layers.map(\.id))
        XCTAssertEqual(doc.pages[1].activeLayer.name, "A")
        XCTAssertEqual(doc.layerIDs.count, 4)
        XCTAssertNotEqual(doc.pages[0].layers[0].objects[0].id, doc.pages[1].layers[0].objects[0].id)
        XCTAssertNoThrow(try NotebookPackage.validate(doc))
    }

    func testFourRotationsAreIdentity() {
        var doc = document(1)
        doc.pages[0].background = .pdf(assetID: UUID(), pageIndex: 0, rotation: 0)
        doc.pages[0].layers[0].objects = [CanvasObject(type: "image", x: 10, y: 20, width: 100, height: 50)]
        let original = doc.pages[0]
        var point = (x: 100.0, y: 30.0)
        for step in 1...4 {
            point = PageRotation.clockwise(pageSize: doc.pages[0].size).apply(x: point.x, y: point.y)
            doc.rotatePageClockwise(original.id)
            if step == 1 {
                XCTAssertEqual(doc.pages[0].size, original.size.swapped)
                XCTAssertEqual(point.x, original.size.height - 30, accuracy: 1e-9)
                XCTAssertEqual(point.y, 100, accuracy: 1e-9)
                // The object's centre moves exactly like a point of ink.
                let object = doc.pages[0].layers[0].objects[0]
                XCTAssertEqual(object.x + object.width / 2, original.size.height - 45, accuracy: 1e-9)
                XCTAssertEqual(object.y + object.height / 2, 60, accuracy: 1e-9)
            }
        }
        XCTAssertEqual(point.x, 100, accuracy: 1e-9)
        XCTAssertEqual(point.y, 30, accuracy: 1e-9)
        XCTAssertEqual(doc.pages[0].size, original.size)
        XCTAssertEqual(doc.pages[0].background, original.background)
        XCTAssertEqual(doc.pages[0].layers[0].objects[0].x, 10, accuracy: 1e-9)
    }

    func testToolSettings() {
        var tools = ToolSettings()
        tools.select(.pen(.fountain))
        tools.toggleEraser()
        XCTAssertEqual(tools.selected, .eraser)
        tools.toggleEraser()
        XCTAssertEqual(tools.selected, .pen(.fountain))
        tools.select(.pen(.fountain)) // Selecting again must not lose the previous tool.
        tools.switchToPrevious()
        XCTAssertEqual(tools.selected, .eraser)
        tools.setStyle(PenStyle(color: HexColor(rgb: 0), width: 500, opacity: 3), for: .pencil)
        XCTAssertEqual(tools.style(for: .pencil).width, 16)
        XCTAssertEqual(tools.style(for: .pencil).opacity, 1)
        XCTAssertEqual(tools.style(for: .ballpoint), PenKind.ballpoint.defaultStyle)
    }
}
