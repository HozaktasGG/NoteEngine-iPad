import XCTest
@testable import NoteEngineCore

final class EditorGeometryTests: XCTestCase {
    private let sizes = [PageSize(width: 600, height: 800), PageSize(width: 800, height: 600), PageSize(width: 600, height: 800)]

    func testLayoutCentersPagesAndStacksThem() {
        let layout = PageLayout(pageSizes: sizes, scale: 0.5, viewportWidth: 1000, spacing: 20, margin: 10)
        XCTAssertEqual(layout.frames[0], CGRect(x: 350, y: 10, width: 300, height: 400))
        XCTAssertEqual(layout.frames[1], CGRect(x: 300, y: 430, width: 400, height: 300))
        XCTAssertEqual(layout.contentSize, CGSize(width: 1000, height: 1160))
        let zoomed = PageLayout(pageSizes: sizes, scale: 2, viewportWidth: 1000, spacing: 20, margin: 10)
        XCTAssertEqual(zoomed.contentSize.width, 1620)
    }

    func testOnlyVisiblePagesAreReported() {
        let layout = PageLayout(pageSizes: Array(repeating: .a4, count: 500), scale: 1, viewportWidth: 700)
        let pitch = PageSize.a4.height + 24
        let rect = CGRect(x: 0, y: pitch * 200 + 100, width: 700, height: 900)
        XCTAssertEqual(layout.pages(in: rect), 200..<202)
        XCTAssertEqual(layout.pages(in: rect, overscan: 900), 199..<203)
        XCTAssertEqual(layout.pages(in: CGRect(x: 0, y: -500, width: 700, height: 100)), 0..<0)
        XCTAssertEqual(PageLayout(pageSizes: [], scale: 1, viewportWidth: 700).pages(in: rect), 0..<0)
        // Agrees with a straightforward scan everywhere.
        for y in stride(from: -1000.0, to: Double(layout.contentSize.height) + 1000, by: 333) {
            let probe = CGRect(x: 0, y: y, width: 700, height: 900)
            let expected = layout.frames.indices.filter { layout.frames[$0].maxY > probe.minY && layout.frames[$0].minY < probe.maxY }
            XCTAssertEqual(Array(layout.pages(in: probe)), expected)
        }
    }

    func testPageAtPositionPicksTheNearest() {
        let layout = PageLayout(pageSizes: sizes, scale: 0.5, viewportWidth: 1000, spacing: 20, margin: 10)
        XCTAssertEqual(layout.page(at: 0), 0)
        XCTAssertEqual(layout.page(at: 415), 0)
        XCTAssertEqual(layout.page(at: 425), 1)
        XCTAssertEqual(layout.page(at: 9999), 2)
    }

    func testAnchorSurvivesZoom() {
        let before = PageLayout(pageSizes: sizes, scale: 0.8, viewportWidth: 1000)
        let after = PageLayout(pageSizes: sizes, scale: 3.1, viewportWidth: 1000)
        for point in [CGPoint(x: 500, y: 900), CGPoint(x: 20, y: 5), CGPoint(x: 700, y: 1500)] {
            let anchor = before.anchor(at: point)
            let back = after.anchor(at: after.point(for: anchor))
            XCTAssertEqual(back.page, anchor.page)
            XCTAssertEqual(back.x, anchor.x, accuracy: 1e-6)
            XCTAssertEqual(back.y, anchor.y, accuracy: 1e-6)
        }
    }

    func testFitScales() {
        let fit = PageLayout.fitWidthScale(pageSizes: sizes, viewportWidth: 848)
        XCTAssertEqual(fit, 1, accuracy: 1e-9)
        XCTAssertEqual(PageLayout.fitPageScale(page: sizes[0], viewport: CGSize(width: 2000, height: 448)), 0.5, accuracy: 1e-9)
        XCTAssertGreaterThan(PageLayout.fitWidthScale(pageSizes: sizes, viewportWidth: 0), 0)
    }

    func testCanvasCoversSmallPagesCompletely() {
        let page = CGSize(width: 900, height: 1300)
        let frame = CanvasWindow.frame(
            page: page, visible: CGRect(x: 0, y: 700, width: 900, height: 600), viewport: CGSize(width: 1000, height: 800), current: nil)
        XCTAssertEqual(frame, CGRect(origin: .zero, size: page))
    }

    /// Scrolls across a page at high zoom and checks the three promises: the visible part is always
    /// covered, the canvas stays bounded, and it is relaid out rarely.
    func testCanvasWindowWhileScrolling() {
        let page = CGSize(width: 4000, height: 6000), viewport = CGSize(width: 1000, height: 800)
        var current: CGRect?
        var moves = 0
        for step in 0..<1000 {
            let origin = CGPoint(x: Double(step) * 3, y: Double(step) * 5.2)
            let visible = CGRect(origin: origin, size: viewport)
            let frame = CanvasWindow.frame(page: page, visible: visible, viewport: viewport, current: current)
            XCTAssertTrue(frame.covers(visible.intersection(CGRect(origin: .zero, size: page))))
            XCTAssertLessThanOrEqual(frame.width, 2000)
            XCTAssertLessThanOrEqual(frame.height, 1600)
            if frame != current { moves += 1 }
            current = frame
        }
        XCTAssertLessThan(moves, 20)
    }

    func testPaperTilesAgreeWithTheWholePage() {
        let size = PageSize.a4
        let whole = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        for template in PaperTemplate.allCases {
            let paper = Paper(template: template)
            let full = PaperGraphics(paper: paper, size: size, clip: whole)
            XCTAssertEqual(full.lineGroups.isEmpty && full.dots.isEmpty, template == .blank, template.rawValue)
            for line in full.lineGroups.flatMap(\.lines) {
                XCTAssertTrue([line.x1, line.y1, line.x2, line.y2].allSatisfy(\.isFinite))
            }
            XCTAssertEqual(
                PaperGraphics(paper: paper, size: size, clip: CGRect(x: 5000, y: 0, width: 10, height: 10)).lineGroups, [])
        }
        // A squared page's top half and bottom half together have the same rules as the page.
        let paper = Paper(template: .squared)
        func rules(_ rect: CGRect) -> Set<Double> {
            Set(PaperGraphics(paper: paper, size: size, clip: rect).lineGroups.flatMap(\.lines).filter { $0.y1 == $0.y2 }
                .map { ($0.y1 * 1000).rounded() })
        }
        let half = size.height / 2
        XCTAssertEqual(rules(CGRect(x: 0, y: 0, width: size.width, height: half))
            .union(rules(CGRect(x: 0, y: half, width: size.width, height: half))), rules(whole))
    }
}
