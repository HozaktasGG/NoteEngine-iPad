import NoteEngineCore
import PencilKit
import XCTest
@testable import NoteEngine

@MainActor
final class SelectionTests: AppTestCase {
    /// Lower layer: a red line at y = 100 and a blue one at y = 200. Upper, active layer: a red line at
    /// y = 300 and a square object at (300, 400).
    private func makeEngine() -> SelectionEngine {
        let square = CanvasObject(type: "test", x: 300, y: 400, width: 50, height: 50)
        let page = Page(size: .a4, background: .paper(Paper()), layers: [Layer(name: "Lower"), Layer(name: "Upper", objects: [square])])
        return SelectionEngine(page: page, drawings: [
            page.layers[0].id: PKDrawing(strokes: line(100, .red).strokes + line(200, .blue).strokes),
            page.layers[1].id: line(300, .red),
        ])
    }

    private func line(_ y: CGFloat, _ color: UIColor) -> PKDrawing {
        stroke(from: CGPoint(x: 50, y: y), to: CGPoint(x: 250, y: y), color: color, width: 6)
    }

    private let everything = [CGPoint(x: 0, y: 0), CGPoint(x: 595, y: 0), CGPoint(x: 595, y: 841), CGPoint(x: 0, y: 841)]
    private func filter(_ change: (inout SelectionFilter) -> Void) -> SelectionFilter {
        var filter = SelectionFilter()
        change(&filter)
        return filter
    }

    func testFilters() {
        var engine = makeEngine()
        let lower = engine.page.layers[0].id, upper = engine.page.layers[1].id
        let active = engine.select(inside: everything, SelectionFilter())
        XCTAssertEqual(active.strokes, [upper: IndexSet(integer: 0)])
        XCTAssertEqual(active.objects.count, 1)

        let red = engine.select(inside: everything, filter { $0.includesAllLayers = true; $0.inkColor = HexColor(rgb: 0xFF0000); $0.includesObjects = false })
        XCTAssertEqual(red.strokes, [lower: IndexSet(integer: 0), upper: IndexSet(integer: 0)])
        XCTAssertTrue(red.objects.isEmpty)
        XCTAssertFalse(engine.select(inside: everything, filter { $0.includesInk = false }).hasInk)

        engine.page.layers[0].isLocked = true
        XCTAssertNil(engine.select(inside: everything, filter { $0.includesAllLayers = true }).strokes[lower])
        XCTAssertEqual(SelectionEngine.colors(in: engine.drawings.values).first, HexColor(rgb: 0xFF0000))
    }

    func testLoopAndTap() {
        let engine = makeEngine()
        // Encloses the left 60 % of the line at 300.
        let most = [CGPoint(x: 0, y: 280), CGPoint(x: 170, y: 280), CGPoint(x: 170, y: 320), CGPoint(x: 0, y: 320)]
        XCTAssertTrue(engine.select(inside: most, SelectionFilter()).hasInk)
        let little = most.map { CGPoint(x: $0.x == 0 ? 0 : 100, y: $0.y) }
        XCTAssertTrue(engine.select(inside: little, SelectionFilter()).isEmpty)

        XCTAssertEqual(engine.select(at: CGPoint(x: 150, y: 306), tolerance: 12, SelectionFilter())?.hasInk, true)
        XCTAssertNil(engine.select(at: CGPoint(x: 150, y: 340), tolerance: 12, SelectionFilter()))
        XCTAssertEqual(engine.select(at: CGPoint(x: 320, y: 420), tolerance: 12, SelectionFilter())?.objects.count, 1)
    }

    func testMoveScaleRecolorDuplicateDelete() throws {
        var engine = makeEngine()
        let upper = engine.page.layers[1].id
        let selection = engine.select(inside: everything, SelectionFilter())
        let old = try XCTUnwrap(engine.bounds(of: selection))
        let new = CGRect(x: old.minX + 10, y: old.minY + 20, width: old.width * 2, height: old.height * 2)
        engine.move(selection, from: old, to: new)
        let moved = try XCTUnwrap(engine.bounds(of: selection))
        XCTAssertEqual(moved.minX, new.minX, accuracy: 3)
        XCTAssertEqual(moved.maxY, new.maxY, accuracy: 3)
        XCTAssertEqual(engine.page.layers[1].objects[0].width, 100, accuracy: 0.01)
        XCTAssertEqual(Set(engine.changedInk.keys), [upper], "Other layers are not written again")

        engine.recolor(selection, HexColor(rgb: 0x1E9E5A))
        XCTAssertEqual(SelectionEngine.color(of: try XCTUnwrap(engine.drawings[upper]?.strokes.first)), HexColor(rgb: 0x1E9E5A))

        let copy = engine.duplicate(selection, offset: 16)
        XCTAssertEqual(copy.strokes[upper], IndexSet(integer: 1))
        XCTAssertTrue(copy.objects.isDisjoint(with: selection.objects))
        engine.delete(selection)
        XCTAssertEqual(engine.drawings[upper]?.strokes.count, 1)
        XCTAssertEqual(engine.page.layers[1].objects.map(\.id), Array(copy.objects))
    }

    func testMoveToLayer() {
        var engine = makeEngine()
        let lower = engine.page.layers[0].id, upper = engine.page.layers[1].id
        let result = engine.move(engine.select(inside: everything, SelectionFilter()), toLayer: lower)
        XCTAssertEqual(engine.drawings[lower]?.strokes.count, 3)
        XCTAssertEqual(engine.drawings[upper]?.strokes.count, 0)
        XCTAssertEqual(result.strokes, [lower: IndexSet(integer: 2)])
        XCTAssertEqual(engine.page.layers[0].objects.count, 1)
    }

    func testGroupIsDrawnAndUngroupedWhereItIs() async throws {
        let notebook = try await store.createNotebook(title: "Test", folderID: nil, paper: Paper(template: .blank), pageSize: .a4)
        let session = NotebookSession(opened: try await store.openNotebook(notebook.id), store: store)
        let layer = session.currentPage.activeLayerID
        _ = await session.drawing(for: layer)
        session.commit(stroke(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 100), color: .red, width: 20), for: layer, replacing: PKDrawing())

        var engine = SelectionEngine(page: session.currentPage, drawings: try XCTUnwrap(session.cachedVisibleInk(of: session.currentPage)))
        let selection = engine.select(inside: everything, SelectionFilter())
        let frame = try XCTUnwrap(engine.bounds(of: selection))
        let stored = await session.storeGroupInk(engine.groupInk(selection, in: frame))
        let asset = try XCTUnwrap(stored)
        let group = try XCTUnwrap(engine.group(selection, in: frame, inkAssetID: asset.id))
        session.replace(engine.page, ink: engine.changedInk, assets: [asset])
        XCTAssertEqual(session.cachedDrawing(for: layer)?.strokes.count, 0)
        try assertRed(render(session), x: 150 / 595.28, y: 100 / 841.89)

        // Move it 200 pt down, turn it upright and take it apart.
        engine = SelectionEngine(page: session.currentPage, drawings: try XCTUnwrap(session.cachedVisibleInk(of: session.currentPage)))
        let id = try XCTUnwrap(group.singleObject)
        engine.page.updateObject(id) { object in
            object.y += 200
            object.rotation = 90
        }
        _ = try XCTUnwrap(engine.ungroup(id, ink: session.groupInk(asset.id)))
        session.replace(engine.page, ink: engine.changedInk)
        let image = render(session)
        try assertRed(image, x: 150 / 595.28, y: 260 / 841.89)
        try assertRed(image, x: 150 / 595.28, y: 340 / 841.89)
        try assertWhite(image, x: 190 / 595.28, y: 300 / 841.89)
        XCTAssertTrue(session.currentPage.layers[0].objects.isEmpty)

        session.undo()
        session.undo()
        XCTAssertEqual(session.cachedDrawing(for: layer)?.strokes.count, 1, "Each step is one undo")
        await session.flush()
    }

    private func render(_ session: NotebookSession) -> UIImage {
        let page = session.currentPage
        return PageRenderer.image(
            of: session.backgroundContent(of: page), layers: page.layers, drawings: session.cachedVisibleInk(of: page) ?? [:],
            width: page.size.width, scale: 1)
    }

    func testWhiteboardShowsUsedArea() {
        let page = Page(size: .board, background: .paper(Paper(template: .blank)))
        let ink = stroke(from: CGPoint(x: 7000, y: 3000), to: CGPoint(x: 7200, y: 3000), color: .red, width: 30)
        let content = PageBackgroundContent(page: page) { _ in nil }
        let area = PageRenderer.usedArea(of: content, layers: page.layers, drawings: [page.activeLayerID: ink])
        XCTAssertTrue(area.contains(CGPoint(x: 7100, y: 3000)))
        XCTAssertLessThan(area.width, 400)
        let image = PageRenderer.image(of: content, layers: page.layers, drawings: [page.activeLayerID: ink], width: 200, scale: 1)
        XCTAssertNoThrow(try assertRed(image, x: 0.5, y: (3000 - area.minY) / area.height))
    }
}
