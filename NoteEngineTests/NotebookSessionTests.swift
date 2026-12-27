import NoteEngineCore
import PencilKit
import XCTest
@testable import NoteEngine

@MainActor
final class NotebookSessionTests: AppTestCase {
    private func makeSession(pages: Int = 1) async throws -> NotebookSession {
        let notebook = try await store.createNotebook(title: "Test", folderID: nil, paper: Paper(), pageSize: .a4)
        var document = try await store.openNotebook(notebook.id).document
        for index in 1..<max(pages, 1) { document.insertBlankPage(at: index) }
        try await store.save(notebook: notebook.id, document: document, ink: [:])
        return NotebookSession(opened: try await store.openNotebook(notebook.id), store: store)
    }

    private func write(_ drawing: PKDrawing, on session: NotebookSession, page: Int = 0) async throws {
        let layer = session.document.pages[page].activeLayerID
        let old = await session.drawing(for: layer)
        session.commit(drawing, for: layer, replacing: try XCTUnwrap(old))
    }

    func testStrokeSurvivesRelaunch() async throws {
        let session = try await makeSession()
        try await write(stroke(from: .zero, to: CGPoint(x: 100, y: 100)), on: session)
        await session.flush()
        XCTAssertEqual(session.saveState, .saved)
        let relaunched = NotebookSession(
            opened: try await WorkspaceStore(root: store.root).openNotebook(session.id), store: store)
        let drawing = await relaunched.drawing(for: relaunched.document.pages[0].activeLayerID)
        XCTAssertEqual(drawing?.strokes.count, 1)
    }

    func testUndoAndRedoInk() async throws {
        let session = try await makeSession()
        let layer = session.document.pages[0].activeLayerID
        let first = stroke(from: .zero, to: CGPoint(x: 100, y: 0))
        let both = PKDrawing(strokes: first.strokes + stroke(from: .zero, to: CGPoint(x: 0, y: 100)).strokes)
        try await write(first, on: session)
        try await write(both, on: session)
        session.undo()
        XCTAssertEqual(session.cachedDrawing(for: layer)?.strokes.count, 1)
        session.undo()
        XCTAssertEqual(session.cachedDrawing(for: layer)?.strokes.count, 0)
        session.redo()
        session.redo()
        XCTAssertEqual(session.cachedDrawing(for: layer)?.strokes.count, 2)
    }

    /// Ink of distant pages is released from memory. Undo and redo must not turn that into data loss.
    func testRedoAfterReleasingInkKeepsTheDrawing() async throws {
        let session = try await makeSession(pages: 40)
        let layer = session.document.pages[0].activeLayerID
        try await write(stroke(from: .zero, to: CGPoint(x: 100, y: 0)), on: session)
        await session.flush()
        for page in session.document.pages { _ = await session.drawing(for: page.activeLayerID) }
        session.releaseInk(exceptPages: [session.document.pages[39].id])
        session.undo()
        session.redo()
        XCTAssertEqual(session.cachedDrawing(for: layer)?.strokes.count, 1)
    }

    func testDeletedPageCanBeRestoredWithItsInk() async throws {
        let session = try await makeSession(pages: 2)
        let page = session.document.pages[1]
        try await write(stroke(from: .zero, to: CGPoint(x: 50, y: 50)), on: session, page: 1)
        session.deletePages([page.id])
        await session.flush()
        XCTAssertEqual(session.document.pages.count, 1)
        session.undo()
        await session.flush()
        let reopened = try await store.readNotebook(session.id)
        XCTAssertEqual(reopened.document.pages.map(\.id), session.document.pages.map(\.id))
        let ink = try await store.readInk(notebook: session.id, layer: page.activeLayerID)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(ink)).strokes.count, 1)
    }

    func testRotatingAPageRotatesItsInk() async throws {
        let session = try await makeSession()
        let page = session.document.pages[0]
        try await write(stroke(from: CGPoint(x: 100, y: 50), to: CGPoint(x: 300, y: 50)), on: session)
        await session.rotatePage(page.id)
        XCTAssertEqual(session.document.pages[0].size, page.size.swapped)
        let bounds = try XCTUnwrap(session.cachedDrawing(for: page.activeLayerID)?.bounds)
        XCTAssertGreaterThan(bounds.height, bounds.width)
        XCTAssertEqual(bounds.midX, page.size.height - 50, accuracy: 3)
        XCTAssertEqual(bounds.midY, 200, accuracy: 3)
    }

    func testDamagedInkIsNeverOverwritten() async throws {
        let session = try await makeSession()
        let layer = session.document.pages[0].activeLayerID
        let file = store.root.appendingPathComponent("Notebooks/\(session.id.uuidString).noteengine/ink/\(layer.uuidString).ink")
        let damaged = Data("damaged".utf8)
        try damaged.write(to: file)
        let drawing = await session.drawing(for: layer)
        XCTAssertNil(drawing)
        session.commit(stroke(from: .zero, to: CGPoint(x: 9, y: 9)), for: layer, replacing: PKDrawing())
        await session.flush()
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }

    func testLocalIndexFindsPDFText() async throws {
        let index = try LocalIndex.open(at: directory.appendingPathComponent("Index.store"))
        let first = UUID(), second = UUID()
        try await index.setText(["", "Bernoulli equation along a streamline"], for: first)
        try await index.setText([""], for: second)
        let matches = try await index.search(["streamline", "bernoulli"])
        XCTAssertEqual(matches, [first: 1])
        let known = try await index.indexedNotebooks()
        XCTAssertEqual(known, [first, second])
        try await index.setPosition(7, of: first)
        let position = try await index.position(of: first)
        XCTAssertEqual(position, 7)
        try await index.remove(first)
        let empty = try await index.search(["bernoulli"])
        XCTAssertTrue(empty.isEmpty)
    }
}
