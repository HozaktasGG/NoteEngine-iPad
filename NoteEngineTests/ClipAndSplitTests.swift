import NoteEngineCore
import PDFKit
import PencilKit
import XCTest
@testable import NoteEngine

@MainActor
final class ClipAndSplitTests: AppTestCase {
    /// `makePDF` pages are 400 × 600 with a red top-left quarter.
    private func openLecture() async throws -> (AppModel, NotebookSession) {
        let model = AppModel(store: store, index: EmptyIndex())
        await model.importFiles([try makePDF(pages: 2)])
        return (model, try XCTUnwrap(model.activeSession))
    }

    private func region(_ session: NotebookSession, page: Int = 0) -> PageRegion {
        PageRegion(pageID: session.document.pages[page].id, rect: CGRect(x: 100, y: 200, width: 200, height: 200))
    }

    private func image(_ page: Page, of session: NotebookSession) -> UIImage {
        PageRenderer.image(of: session.backgroundContent(of: page), layers: page.layers, drawings: [:], width: page.size.width, scale: 1)
    }

    func testClipShowsTheChosenAreaAndStaysSearchable() async throws {
        let (_, session) = try await openLecture()
        let clip = try await PDFClipper.makeClip(
            of: session.document.pages[0], area: CGRect(x: 100, y: 200, width: 300, height: 250), named: "clip"
        ) { id in session.document.assets.first { $0.id == id }.flatMap(session.assetURL) }
        XCTAssertEqual(clip.size, PageSize(width: 300, height: 250))
        let source = try XCTUnwrap(PDFSource(url: clip.url))
        XCTAssertEqual(source.pageSizes, [clip.size])
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 250)).image {
            source.draw(pageIndex: 0, rotation: 0, size: clip.size, in: $0.cgContext)
        }
        try assertRed(image, x: 50 / 300, y: 50 / 250)
        try assertWhite(image, x: 150 / 300, y: 50 / 250)
        try assertWhite(image, x: 50 / 300, y: 150 / 250)
        XCTAssertTrue(PDFDocument(url: clip.url)?.string?.contains("Bernoulli") ?? false, "Text must stay text")
    }

    func testVerySmallAreaIsEnlarged() async throws {
        let (_, session) = try await openLecture()
        let clip = try await PDFClipper.makeClip(
            of: session.document.pages[0], area: CGRect(x: 2, y: 580, width: 120, height: 12), named: "clip"
        ) { id in session.document.assets.first { $0.id == id }.flatMap(session.assetURL) }
        XCTAssertTrue(clip.size.isValid)
        XCTAssertGreaterThanOrEqual(clip.size.width, 120)
        XCTAssertEqual(PDFSource(url: clip.url)?.pageSizes, [clip.size])
    }

    func testClipIntoNewNotebookIsDrawnAndExported() async throws {
        let (model, lecture) = try await openLecture()
        let added = await model.insertClip(region(lecture), of: lecture, into: .newNotebook(title: "Exercises"), addsBlankPage: false)
        XCTAssertTrue(added)
        let toast = try XCTUnwrap(model.toast)
        XCTAssertEqual(toast.page, 0, "The empty first page of a new notebook is replaced")
        await model.open(toast.notebookID, page: toast.page, beside: true)
        XCTAssertEqual(model.panes, [lecture.id, toast.notebookID])
        let exercises = try XCTUnwrap(model.activeSession)
        XCTAssertEqual(exercises.document.pages.count, 1)

        // The clip is placed at (36, 36) in its original size.
        let page = exercises.document.pages[0]
        let shown = image(page, of: exercises)
        try assertRed(shown, x: 86 / page.size.width, y: 86 / page.size.height)
        try assertWhite(shown, x: 186 / page.size.width, y: 86 / page.size.height)
        let url = try await NotebookExporter(store: store).annotatedPDF(of: exercises.manifest) { _ in }
        XCTAssertTrue(PDFDocument(url: url)?.pageCount == 1)

        let clip = try XCTUnwrap(PDFClip(page.layers[0].objects[0]))
        XCTAssertEqual(clip.sourcePageNumber, 1)
        await model.openSource(of: clip)
        XCTAssertEqual(model.activeTabID, lecture.id)
        XCTAssertEqual(model.panes.count, 2, "The exercise stays on screen")
    }

    func testClipIntoOpenNotebookCanBeUndone() async throws {
        let (model, lecture) = try await openLecture()
        let added = await model.insertClip(region(lecture), of: lecture, into: .notebook(lecture.id), addsBlankPage: true)
        XCTAssertTrue(added)
        XCTAssertEqual(lecture.document.pages.count, 4)
        XCTAssertNotNil(lecture.document.pages[1].layers[0].objects.first, "Right after the page it came from")
        XCTAssertEqual(lecture.document.sourcePDF?.originalName.hasPrefix("source-"), true)
        lecture.undo()
        XCTAssertEqual(lecture.document.pages.count, 2)
        lecture.redo()
        await lecture.flush()
        let saved = try await store.readNotebook(lecture.id).document
        XCTAssertEqual(saved, lecture.document)
    }

    /// Objects above ink of a lower layer must cover it, on screen as in exports.
    func testObjectsRespectLayerOrder() async throws {
        let (model, lecture) = try await openLecture()
        _ = await model.insertClip(region(lecture), of: lecture, into: .notebook(lecture.id), addsBlankPage: false)
        var page = lecture.document.pages[1]
        let object = page.layers[0].objects.removeFirst()
        page.layers.append(Layer(name: "Top", objects: [object]))
        let line = stroke(from: CGPoint(x: 40, y: 86), to: CGPoint(x: 380, y: 86), color: .blue, width: 20)
        let result = PageRenderer.image(
            of: PageBackgroundContent(page: page) { id in lecture.document.assets.first { $0.id == id }.flatMap(lecture.assetURL) },
            layers: page.layers, drawings: [page.layers[0].id: line], width: page.size.width, scale: 1)
        try assertRed(result, x: 86 / page.size.width, y: 86 / page.size.height)
        let uncovered = try color(in: result, x: 300 / page.size.width, y: 86 / page.size.height)
        XCTAssertGreaterThan(uncovered.blue, 200)
        XCTAssertLessThan(uncovered.red, 100)
    }

    func testPanes() async throws {
        let model = AppModel(store: store, index: EmptyIndex())
        var ids: [UUID] = []
        for title in ["A", "B", "C"] {
            let notebook = try await store.createNotebook(title: title, folderID: nil, paper: Paper(), pageSize: .a4)
            model.library.add(notebook)
            ids.append(notebook.id)
            await model.open(notebook.id)
        }
        XCTAssertEqual(model.panes, [ids[2]])
        await model.open(ids[0], beside: true)
        XCTAssertEqual(model.panes, [ids[2], ids[0]])
        XCTAssertEqual(model.activeTabID, ids[0])
        model.focus(ids[2])
        await model.open(ids[1])
        XCTAssertEqual(model.panes, [ids[1], ids[0]], "A tab replaces the active half")
        await model.open(ids[0])
        XCTAssertEqual(model.panes, [ids[1], ids[0]], "A notebook is never shown twice")
        XCTAssertEqual(model.activeTabID, ids[0])
        model.swapPanes()
        XCTAssertEqual(model.panes, [ids[0], ids[1]])
        XCTAssertEqual(model.activeTabID, ids[0])
        await model.close(ids[0])
        XCTAssertEqual(model.panes, [ids[1]])
        XCTAssertEqual(model.activeTabID, ids[1])
        await model.close(ids[1])
        XCTAssertEqual(model.activeTabID, ids[2])
        await model.close(ids[2])
        XCTAssertNil(model.activeTabID)
        XCTAssertFalse(model.isSplit)
    }
}
