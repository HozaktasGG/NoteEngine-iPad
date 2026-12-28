import CoreGraphics
import NoteEngineCore
import UIKit

enum PDFClipper {
    /// Writes an area of a PDF page to a small PDF of its own. Text and drawings stay vector graphics;
    /// handwriting of the user is not included.
    static func makeClip(
        of page: Page, area: CGRect, named name: String, assetURL: (UUID) -> URL?
    ) async throws -> (url: URL, size: PageSize) {
        var bare = page
        bare.layers = [Layer()]
        let content = PageBackgroundContent(page: bare, assetURL: assetURL)
        await content.prepare()
        // Very small pages are not valid; a single line of text gets some space around it. At the edge
        // of the page, all of that space comes from the inner side.
        let bounds = CGRect(x: 0, y: 0, width: page.size.width, height: page.size.height)
        var area = area.insetBy(dx: min((area.width - 40) / 2, 0), dy: min((area.height - 40) / 2, 0)).integral
        area.origin.x = max(min(area.minX, bounds.maxX - area.width), 0)
        area.origin.y = max(min(area.minY, bounds.maxY - area.height), 0)
        area = area.intersection(bounds)
        let url = try TemporaryFiles.url(named: name, extension: "pdf")
        var box = CGRect(origin: .zero, size: area.size)
        guard PageSize(width: area.width, height: area.height).isValid,
              let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw NoteEngineError.fileOperation("cannot create the clip")
        }
        context.beginPage(mediaBox: &box)
        context.translateBy(x: 0, y: box.height)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: box)
        context.translateBy(x: -area.minX, y: -area.minY)
        PageRenderer.drawBackground(content, clip: area, in: context)
        context.endPage()
        context.closePDF()
        return (url, PageSize(width: area.width, height: area.height))
    }
}
