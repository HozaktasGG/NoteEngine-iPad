import XCTest
@testable import NoteEngineCore

final class LayerTests: XCTestCase {
    private func makePage(_ names: [String]) -> Page {
        Page(size: .a4, background: .paper(Paper()), layers: names.map { Layer(name: $0) })
    }

    func testAddInsertsAboveActiveLayer() {
        var page = makePage(["A", "B"])
        page.activeLayerID = page.layers[0].id
        let new = page.addLayer(name: page.nextLayerName)
        XCTAssertEqual(page.layers.map(\.name), ["A", "Layer 3", "B"])
        XCTAssertEqual(page.activeLayerID, new.id)
        page.addLayer(name: "Layer 5")
        XCTAssertEqual(page.nextLayerName, "Layer 6")
    }

    func testDeleteKeepsOneLayerAndAValidActiveLayer() {
        var page = makePage(["A", "B", "C"])
        page.activeLayerID = page.layers[0].id
        XCTAssertTrue(page.deleteLayer(page.layers[0].id))
        XCTAssertEqual(page.activeLayer.name, "B")
        page.activeLayerID = page.layers[1].id
        XCTAssertTrue(page.deleteLayer(page.layers[1].id))
        XCTAssertEqual(page.activeLayer.name, "B")
        XCTAssertFalse(page.deleteLayer(page.layers[0].id))
        XCTAssertEqual(page.layers.count, 1)
        XCTAssertFalse(page.deleteLayer(UUID()))
    }

    func testMove() {
        var page = makePage(["A", "B", "C"])
        page.moveLayer(page.layers[0].id, to: 2)
        XCTAssertEqual(page.layers.map(\.name), ["B", "C", "A"])
        page.moveLayer(page.layers[2].id, to: -4)
        XCTAssertEqual(page.layers.map(\.name), ["A", "B", "C"])
    }

    func testDuplicateCopiesObjectsWithFreshIDs() throws {
        var page = makePage(["A"])
        page.layers[0].objects = [CanvasObject(type: "text", x: 0, y: 0, width: 10, height: 10)]
        let original = page.layers[0]
        let copy = try XCTUnwrap(page.duplicateLayer(original.id))
        XCTAssertEqual(copy.source, original.id)
        XCTAssertEqual(page.layers[1].id, copy.copy)
        XCTAssertEqual(page.activeLayerID, copy.copy)
        XCTAssertNotEqual(page.layers[1].objects[0].id, original.objects[0].id)
        XCTAssertEqual(page.layers[0], original)
    }

    func testMergeOnlyCompatibleLayers() throws {
        var page = makePage(["A", "B"])
        let lower = page.layers[0].id, upper = page.layers[1].id
        XCTAssertNil(page.mergeTarget(for: lower))
        for change: (inout Layer) -> Void in [{ $0.isLocked = true }, { $0.isVisible = false }, { $0.opacity = 0.5 }] {
            for index in 0...1 {
                var incompatible = page
                change(&incompatible.layers[index])
                XCTAssertNil(incompatible.mergeLayerDown(upper))
                XCTAssertEqual(incompatible.layers.count, 2)
            }
        }
        page.layers[0].objects = [CanvasObject(type: "a", x: 0, y: 0, width: 1, height: 1)]
        page.layers[1].objects = [CanvasObject(type: "b", x: 0, y: 0, width: 1, height: 1)]
        let merged = try XCTUnwrap(page.mergeLayerDown(upper))
        XCTAssertEqual(merged.source, upper)
        XCTAssertEqual(merged.copy, lower)
        XCTAssertEqual(page.layers.count, 1)
        XCTAssertEqual(page.layers[0].objects.map(\.type), ["a", "b"])
        XCTAssertEqual(page.activeLayerID, lower)
    }

    func testBookmarks() throws {
        var document = NotebookDocument(pages: [makePage(["A"]), makePage(["A"])], defaultPaper: Paper(), defaultPageSize: .a4)
        document.updatePage(document.pages[1].id) { $0.bookmark = "Exam topic" }
        document.updatePage(UUID()) { $0.bookmark = "Nowhere" }
        let decoded = try DocumentCoding.decode(NotebookDocument.self, from: DocumentCoding.encode(document))
        XCTAssertEqual(decoded.pages.map(\.bookmark), [nil, "Exam topic"])
        XCTAssertNil(document.duplicatePage(document.pages[1].id)?.page.bookmark)
    }

    func testFindPageShowingPDFPage() {
        let asset = UUID()
        let pages = [2, 0, 1].map { Page(size: .a4, background: .pdf(assetID: asset, pageIndex: $0, rotation: 90)) }
        let document = NotebookDocument(pages: pages, defaultPaper: Paper(), defaultPageSize: .a4)
        XCTAssertEqual(document.pageIndex(showing: 0, of: asset), 1)
        XCTAssertNil(document.pageIndex(showing: 5, of: asset))
        XCTAssertNil(document.pageIndex(showing: 0, of: UUID()))
    }
}
