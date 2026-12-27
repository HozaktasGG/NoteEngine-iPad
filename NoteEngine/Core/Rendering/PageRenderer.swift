import CoreGraphics
import NoteEngineCore
import PencilKit
import UIKit

/// Everything needed to draw a page background, detached from the live document so that it can be
/// used on any thread.
struct PageBackgroundContent: Equatable, Sendable {
    let size: PageSize
    let background: PageBackground
    let pdfURL: URL?

    /// - Parameter assetURL: resolves an asset id to its file.
    init(page: Page, assetURL: (UUID) -> URL?) {
        size = page.size
        background = page.background
        pdfURL = page.background.pdfAssetID.flatMap(assetURL)
    }

    /// Call before drawing something that is not redrawn later, such as a thumbnail or an export.
    func prepare() async {
        if let pdfURL { await PDFSourceCache.shared.source(for: pdfURL)?.annotationsReady() }
    }

    var baseColor: UIColor {
        if case .paper(let paper) = background { return UIColor(paper.color) }
        return .white
    }
}

/// Draws pages for the screen, thumbnails and export. All functions expect a context with its origin
/// at the top left and one unit per PDF point.
enum PageRenderer {
    static func drawBackground(_ content: PageBackgroundContent, clip: CGRect, in context: CGContext) {
        let bounds = CGRect(x: 0, y: 0, width: content.size.width, height: content.size.height)
        context.setFillColor(content.baseColor.cgColor)
        context.fill(bounds.intersection(clip))
        switch content.background {
        case .paper(let paper):
            draw(PaperGraphics(paper: paper, size: content.size, clip: clip), in: context)
        case .pdf(_, let pageIndex, let rotation):
            guard let url = content.pdfURL, let source = PDFSourceCache.shared.source(for: url) else { return }
            source.draw(pageIndex: pageIndex, rotation: rotation, size: content.size, in: context)
        }
    }

    private static func draw(_ graphics: PaperGraphics, in context: CGContext) {
        for group in graphics.lineGroups {
            context.setStrokeColor(UIColor(group.color).cgColor)
            context.setLineWidth(group.width)
            for line in group.lines {
                context.move(to: CGPoint(x: line.x1, y: line.y1))
                context.addLine(to: CGPoint(x: line.x2, y: line.y2))
            }
            context.strokePath()
        }
        if !graphics.dots.isEmpty {
            context.setFillColor(UIColor(graphics.dotColor).cgColor)
            let radius = graphics.dotRadius
            for dot in graphics.dots {
                context.addEllipse(in: CGRect(
                    x: Double(dot.x) - radius, y: Double(dot.y) - radius, width: radius * 2, height: radius * 2))
            }
            context.fillPath()
        }
    }

    /// Draws the visible ink layers back to front.
    /// - Parameter scale: pixels per point for the rasterized ink.
    static func drawInk(
        layers: [Layer], drawings: [UUID: PKDrawing], size: PageSize, scale: CGFloat, in context: CGContext
    ) {
        let page = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        for layer in layers where layer.isVisible {
            guard let drawing = drawings[layer.id], !drawing.strokes.isEmpty else { continue }
            let area = drawing.bounds.insetBy(dx: -2, dy: -2).intersection(page)
            guard !area.isNull, !area.isEmpty, let image = inkImage(drawing, area: area, scale: scale) else { continue }
            context.saveGState()
            context.setAlpha(layer.opacity)
            // `draw(_:in:)` puts the image's top at maximum y, which is the bottom here.
            context.translateBy(x: area.minX, y: area.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: area.size))
            context.restoreGState()
        }
    }

    /// PencilKit inverts ink colours in dark mode. Ink belongs to the paper, not to the app theme,
    /// so it is always rendered with light traits.
    static func inkImage(_ drawing: PKDrawing, area: CGRect, scale: CGFloat) -> CGImage? {
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = drawing.image(from: area, scale: scale)
        }
        return image?.cgImage
    }

    /// A complete page image that is `width` points wide.
    static func image(
        of content: PageBackgroundContent, layers: [Layer], drawings: [UUID: PKDrawing], width: CGFloat, scale: CGFloat
    ) -> UIImage {
        let factor = width / content.size.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let size = CGSize(width: width, height: (content.size.height * factor).rounded())
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.scaleBy(x: factor, y: factor)
            let bounds = CGRect(x: 0, y: 0, width: content.size.width, height: content.size.height)
            drawBackground(content, clip: bounds, in: context)
            drawInk(layers: layers, drawings: drawings, size: content.size, scale: max(factor * scale, 0.5), in: context)
        }
    }
}
