import NoteEngineCore
import PDFKit
import PencilKit
import XCTest
@testable import NoteEngine

@MainActor
final class RenderingTests: AppTestCase {
    private func render(_ page: Page, pdf: URL? = nil, drawings: [UUID: PKDrawing] = [:]) -> UIImage {
        PageRenderer.image(
            of: PageBackgroundContent(page: page) { _ in pdf }, layers: page.layers, drawings: drawings,
            width: page.size.width, scale: 1)
    }

    func testPDFPageIsUprightAndRotatesClockwise() throws {
        let url = try makePDF()
        let size = try XCTUnwrap(PDFSource(url: url)?.pageSizes.first)
        XCTAssertEqual(size, PageSize(width: 400, height: 600))
        // The red quarter moves clockwise: top left, top right, bottom right, bottom left.
        let expected: [(CGFloat, CGFloat)] = [(0.25, 0.25), (0.75, 0.25), (0.75, 0.75), (0.25, 0.75)]
        for (turns, position) in expected.enumerated() {
            let page = Page(
                size: turns % 2 == 0 ? size : size.swapped,
                background: .pdf(assetID: UUID(), pageIndex: 0, rotation: turns * 90))
            let image = render(page, pdf: url)
            try assertRed(image, x: position.0, y: position.1)
            try assertWhite(image, x: 1 - position.0, y: position.1 == 0.25 ? 0.9 : 0.1)
        }
    }

    func testInkIsUprightAndKeepsItsColorInDarkMode() throws {
        let page = Page(size: PageSize(width: 400, height: 600), background: .paper(Paper(template: .blank)))
        let red = stroke(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 200, y: 60), color: .red, width: 30)
        let black = stroke(from: CGPoint(x: 40, y: 300), to: CGPoint(x: 200, y: 300), width: 30)
        var image: UIImage!
        UITraitCollection(userInterfaceStyle: .dark).performAsCurrent {
            image = render(page, drawings: [page.activeLayerID: PKDrawing(strokes: red.strokes + black.strokes)])
        }
        try assertRed(image, x: 0.3, y: 0.1)
        try assertWhite(image, x: 0.3, y: 0.9)
        XCTAssertLessThan(try color(in: image, x: 0.3, y: 0.5).red, 80, "black ink must stay black")
    }

    func testPDFTextIsExtractedForSearch() async throws {
        let text = await PDFImporter.extractText(from: try makePDF(pages: 2))
        XCTAssertEqual(text.count, 2)
        XCTAssertTrue(text[1].contains("Bernoulli"))
    }

    func testUnreadablePDFIsRejected() async throws {
        let url = directory.appendingPathComponent("broken.pdf")
        try Data("not a pdf".utf8).write(to: url)
        do {
            _ = try await PDFImporter.importPDF(at: url, folderID: nil, defaultPaper: Paper(), into: store)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? NoteEngineError, .invalidPDF)
        }
    }

    func testAnnotatedExportContainsPDFTextAndInk() async throws {
        let notebook = try await PDFImporter.importPDF(
            at: try makePDF(pages: 3), folderID: nil, defaultPaper: Paper(), into: store)
        let layer = try await store.openNotebook(notebook.id).document.pages[1].activeLayerID
        let ink = stroke(from: CGPoint(x: 240, y: 100), to: CGPoint(x: 380, y: 100), color: .red, width: 30)
        try await store.save(notebook: notebook.id, document: nil, ink: [layer: ink.dataRepresentation()])

        let url = try await NotebookExporter(store: store).annotatedPDF(of: notebook) { _ in }
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(document.pageCount, 3)
        XCTAssertTrue(document.page(at: 1)?.string?.contains("Bernoulli page 2") ?? false, "text must stay selectable")
        XCTAssertEqual(document.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 400, height: 600))
        let page = Page(size: PageSize(width: 400, height: 600), background: .pdf(assetID: UUID(), pageIndex: 1, rotation: 0))
        try assertRed(render(page, pdf: url), x: 0.75, y: 100.0 / 600)
        let original = try await NotebookExporter(store: store).originalPDF(of: notebook)
        XCTAssertEqual(PDFDocument(url: original)?.pageCount, 3)
    }
}
