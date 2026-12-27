import NoteEngineCore
import PDFKit
import XCTest
@testable import NoteEngine

@MainActor
final class PDFNavigationTests: AppTestCase {
    /// A white 400 × 600 page with a filled red square annotation 20 pt from the left and 30 pt from
    /// the top of the visible area.
    private func makeAnnotatedPDF(crop: CGRect? = nil, rotation: Int = 0) throws -> URL {
        let blank = directory.appendingPathComponent("blank.pdf"), url = directory.appendingPathComponent("annotated-\(UUID().uuidString).pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).writePDF(to: blank) { $0.beginPage() }
        let document = try XCTUnwrap(PDFDocument(url: blank))
        let page = try XCTUnwrap(document.page(at: 0))
        let visible = crop ?? CGRect(x: 0, y: 0, width: 400, height: 600)
        page.setBounds(visible, for: .cropBox)
        let square = PDFAnnotation(
            bounds: CGRect(x: visible.minX + 20, y: visible.maxY - 30 - 80, width: 80, height: 80), forType: .square, withProperties: nil)
        square.color = .red
        square.interiorColor = .red
        page.addAnnotation(square)
        page.rotation = rotation
        XCTAssertTrue(document.write(to: url))
        return url
    }

    private func render(_ url: URL, rotation: Int = 0) async throws -> UIImage {
        let source = try XCTUnwrap(PDFSource(url: url))
        let own = source.pageSizes[0]
        let page = Page(
            size: rotation % 180 == 0 ? own : own.swapped, background: .pdf(assetID: UUID(), pageIndex: 0, rotation: rotation))
        let content = PageBackgroundContent(page: page) { _ in url }
        await content.prepare()
        return PageRenderer.image(
            of: content, layers: page.layers, drawings: [:], width: page.size.width, scale: 1)
    }

    func testAnnotationsInTheFileAreDrawnInPlace() async throws {
        let image = try await render(makeAnnotatedPDF())
        try assertRed(image, x: 60 / 400, y: 70 / 600)
        try assertWhite(image, x: 60 / 400, y: 130 / 600)
        try assertWhite(image, x: 60 / 400, y: 530 / 600)
    }

    func testAnnotationsFollowCropBox() async throws {
        let image = try await render(makeAnnotatedPDF(crop: CGRect(x: 50, y: 100, width: 300, height: 400)))
        try assertRed(image, x: 60 / 300, y: 70 / 400)
        try assertWhite(image, x: 120 / 300, y: 70 / 400)
        try assertWhite(image, x: 60 / 300, y: 130 / 400)
    }

    /// A highlight must colour the paper but leave the text under it readable.
    func testHighlightKeepsTextReadable() async throws {
        let url = directory.appendingPathComponent("highlight.pdf")
        let document = try XCTUnwrap(PDFDocument(url: try makePDF()))
        let highlight = PDFAnnotation(bounds: CGRect(x: 100, y: 450, width: 200, height: 60), forType: .highlight, withProperties: nil)
        highlight.color = .yellow
        document.page(at: 0)?.addAnnotation(highlight)
        XCTAssertTrue(document.write(to: url))
        let image = try await render(url)
        try assertRed(image, x: 150 / 400, y: 120 / 600) // Red paint under the highlight
        let paper = try color(in: image, x: 250 / 400, y: 120 / 600)
        XCTAssertTrue(paper.red > 200 && paper.green > 200 && paper.blue < 140, "\(paper)")
    }

    func testAnnotationsFollowRotation() async throws {
        // Clockwise by 90°: 30 pt from the top becomes 30 pt from the right.
        for image in [try await render(makeAnnotatedPDF(), rotation: 90), try await render(makeAnnotatedPDF(rotation: 90))] {
            try assertRed(image, x: 1 - 70 / 600, y: 60 / 400)
            try assertWhite(image, x: 70 / 600, y: 60 / 400)
            try assertWhite(image, x: 1 - 130 / 600, y: 60 / 400)
        }
    }

    func testSearchFindsTextAndItsPlace() async throws {
        let url = try makePDF(pages: 3)
        let navigator = PDFNavigator(url: url)
        let all = await navigator.search("bernoulli")
        XCTAssertEqual(all.map(\.pageIndex), [0, 1, 2])
        XCTAssertEqual(all[1].match, "Bernoulli")
        XCTAssertTrue(all[1].after.contains("page 2"), all[1].after)
        let none = await navigator.search("Navier")
        XCTAssertTrue(none.isEmpty)
        let short = await navigator.search(" b ")
        XCTAssertTrue(short.isEmpty)

        // The text starts at (220, 400) from the top left of a 400 × 600 page.
        let source = try XCTUnwrap(PDFSource(url: url)), area = try XCTUnwrap(all[0].areas.first)
        let upright = try XCTUnwrap(source.displayedRect(area, pageIndex: 0, rotation: 0, size: PageSize(width: 400, height: 600)))
        XCTAssertEqual(upright.minX, 220, accuracy: 4)
        XCTAssertEqual(upright.midY, 408, accuracy: 6)
        let turned = try XCTUnwrap(source.displayedRect(area, pageIndex: 0, rotation: 90, size: PageSize(width: 600, height: 400)))
        XCTAssertEqual(turned.minY, 220, accuracy: 4)
        XCTAssertEqual(turned.midX, 600 - 408, accuracy: 6)
    }

    func testOutline() async throws {
        let url = directory.appendingPathComponent("outline.pdf")
        let document = try XCTUnwrap(PDFDocument(url: try makePDF(pages: 3)))
        let root = PDFOutline(), chapter = PDFOutline(), section = PDFOutline()
        chapter.label = "Chapter"
        chapter.destination = PDFDestination(page: try XCTUnwrap(document.page(at: 1)), at: .zero)
        section.label = "Section"
        section.destination = PDFDestination(page: try XCTUnwrap(document.page(at: 2)), at: .zero)
        chapter.insertChild(section, at: 0)
        root.insertChild(chapter, at: 0)
        document.outlineRoot = root
        XCTAssertTrue(document.write(to: url))
        let items = await PDFNavigator(url: url).outline()
        XCTAssertEqual(items.map(\.title), ["Chapter", "Section"])
        XCTAssertEqual(items.map(\.level), [0, 1])
        XCTAssertEqual(items.map(\.pageIndex), [1, 2])
    }
}
