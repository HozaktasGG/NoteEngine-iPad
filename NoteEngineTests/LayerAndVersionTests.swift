import NoteEngineCore
import PencilKit
import XCTest
@testable import NoteEngine

@MainActor
final class LayerAndVersionTests: AppTestCase {
    private func makeSession() async throws -> NotebookSession {
        let notebook = try await store.createNotebook(title: "Test", folderID: nil, paper: Paper(), pageSize: .a4)
        return NotebookSession(opened: try await store.openNotebook(notebook.id), store: store)
    }

    private func write(_ drawing: PKDrawing, on session: NotebookSession) async throws {
        let layer = session.currentPage.activeLayerID
        let old = await session.drawing(for: layer)
        session.commit(drawing, for: layer, replacing: try XCTUnwrap(old))
    }

    private let diagonal = (CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100))

    func testMergeCombinesInkAndUndoSeparatesItAgain() async throws {
        let session = try await makeSession()
        let first = session.currentPage.activeLayerID
        try await write(stroke(from: diagonal.0, to: diagonal.1, color: .red), on: session)
        session.addLayer()
        let second = session.currentPage.activeLayerID
        XCTAssertNotEqual(first, second)
        try await write(stroke(from: diagonal.0, to: diagonal.1, color: .blue), on: session)
        XCTAssertEqual(session.cachedDrawing(for: first)?.strokes.count, 1, "Writing changes the active layer only")

        await session.mergeLayerDown(second)
        XCTAssertEqual(session.currentPage.layers.map(\.id), [first])
        XCTAssertEqual(session.cachedDrawing(for: first)?.strokes.count, 2)
        await session.flush()

        session.undo()
        XCTAssertEqual(session.currentPage.layers.map(\.id), [first, second])
        XCTAssertEqual(session.cachedDrawing(for: first)?.strokes.count, 1)
        await session.flush()
        let relaunched = NotebookSession(opened: try await store.openNotebook(session.id), store: store)
        let counts = [await relaunched.drawing(for: first)?.strokes.count, await relaunched.drawing(for: second)?.strokes.count]
        XCTAssertEqual(counts, [1, 1])
    }

    func testDuplicatedLayerHasItsOwnInk() async throws {
        let session = try await makeSession()
        let first = session.currentPage.activeLayerID
        try await write(stroke(from: diagonal.0, to: diagonal.1), on: session)
        await session.duplicateLayer(first)
        try await write(PKDrawing(), on: session)
        XCTAssertEqual(session.cachedDrawing(for: first)?.strokes.count, 1)
        XCTAssertEqual(session.cachedDrawing(for: session.currentPage.activeLayerID)?.strokes.count, 0)
    }

    func testChoosingALayerIsSavedButIsNoUndoStep() async throws {
        let session = try await makeSession()
        let first = session.currentPage.activeLayerID
        session.addLayer()
        await session.flush()
        session.activateLayer(first)
        await session.flush()
        let saved = try await store.readNotebook(session.id).document
        XCTAssertEqual(saved.pages[0].activeLayerID, first)
        session.undo()
        XCTAssertEqual(session.currentPage.layers.count, 1)
    }

    func testRestoringAVersionReplacesTheOpenTab() async throws {
        let model = AppModel(store: store, index: EmptyIndex())
        let notebook = try await store.createNotebook(title: "Test", folderID: nil, paper: Paper(), pageSize: .a4)
        model.library.add(notebook)
        await model.open(notebook.id)
        var session = try XCTUnwrap(model.activeSession)
        try await write(stroke(from: diagonal.0, to: diagonal.1), on: session)
        await session.flush()
        let saved = try await store.createVersion(of: notebook.id, reason: .manual, name: "One stroke")
        let version = try XCTUnwrap(saved)
        try await write(PKDrawing(), on: session)

        let restored = await model.restore(version, in: session)
        XCTAssertTrue(restored)
        XCTAssertFalse(model.activeSession === session)
        session = try XCTUnwrap(model.activeSession)
        let drawing = await session.drawing(for: session.currentPage.activeLayerID)
        XCTAssertEqual(drawing?.strokes.count, 1)
        XCTAssertEqual(model.tabs.count, 1)

        // The erased state, which was never saved explicitly, is in the history as well.
        let history = try await store.versions(of: notebook.id)
        XCTAssertEqual(history.first?.reason, .beforeRestore)
    }

    func testFirstChangeKeepsThePreviousState() async throws {
        let session = try await makeSession()
        try await write(stroke(from: diagonal.0, to: diagonal.1), on: session)
        await session.flush()
        let versions = try await store.versions(of: session.id)
        XCTAssertEqual(versions.count, 1)
        let ink = try await store.readInk(of: versions[0], notebook: session.id, layer: session.currentPage.activeLayerID)
        XCTAssertNil(ink, "The version shows the page before the first stroke")
    }
}
