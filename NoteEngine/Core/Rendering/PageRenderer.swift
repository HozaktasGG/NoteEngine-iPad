import CoreGraphics
import NoteEngineCore
import PencilKit
import UIKit

/// Everything needed to draw a page except ink, detached from the live document so that it can be
/// used on any thread.
struct PageBackgroundContent: Equatable, Sendable {
    let size: PageSize
    let background: PageBackground
    let pdfURL: URL?
    /// The lowest layer. Nothing but the page lies below its objects, so they are drawn as part of the
    /// background: as tiles, sharp at any zoom.
    let bottomLayer: Layer
    private let assetURLs: [UUID: URL]
    /// Pixels per point for ink in groups when the context does not tell, as in PDF export.
    var minimumInkScale: CGFloat = 0

    /// - Parameter assetURL: resolves an asset id to its file.
    init(page: Page, assetURL: (UUID) -> URL?) {
        size = page.size
        background = page.background
        pdfURL = page.background.pdfAssetID.flatMap(assetURL)
        bottomLayer = page.layers[0]
        var urls: [UUID: URL] = [:]
        for id in Set(page.layers.flatMap(\.objects).flatMap(\.assetIDs)) { urls[id] = assetURL(id) }
        assetURLs = urls
    }

    /// Whether two contents differ in their objects at most.
    func isSamePage(as other: PageBackgroundContent) -> Bool {
        size == other.size && background == other.background && pdfURL == other.pdfURL
    }

    func url(of asset: UUID) -> URL? { assetURLs[asset] }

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
        drawObjects(of: content.bottomLayer, content: content, clip: clip, in: context)
    }

    /// Objects of types this version does not know are kept in the document and not drawn.
    static func drawObjects(of layer: Layer, content: PageBackgroundContent, clip: CGRect = .infinite, in context: CGContext) {
        guard layer.isVisible else { return }
        for object in layer.objects where object.boundingBox.insetBy(dx: -1, dy: -1).intersects(clip) {
            place(object, alpha: layer.opacity, content: content, in: context)
        }
    }

    private static func place(_ object: CanvasObject, alpha: Double, content: PageBackgroundContent, in context: CGContext) {
        context.saveGState()
        context.setAlpha(alpha)
        context.translateBy(x: object.x + object.width / 2, y: object.y + object.height / 2)
        context.rotate(by: object.rotation * .pi / 180)
        context.translateBy(x: -object.width / 2, y: -object.height / 2)
        // One transparency layer, or a translucent clip would show its own white paper through its text.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setAlpha(1)
        draw(object, content: content, in: context)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Draws an object into (0, 0, width, height).
    private static func draw(_ object: CanvasObject, content: PageBackgroundContent, in context: CGContext) {
        if let clip = PDFClip(object) {
            guard let url = content.url(of: clip.assetID), let source = PDFSourceCache.shared.source(for: url),
                  let natural = source.pageSizes.first else { return }
            context.scaleBy(x: object.width / natural.width, y: object.height / natural.height)
            source.draw(pageIndex: 0, rotation: 0, size: natural, in: context)
        } else if let image = ImageObject(object) {
            guard let url = content.url(of: image.assetID), let picture = AssetCache.shared.image(at: url) else { return }
            context.interpolationQuality = .high
            context.translateBy(x: 0, y: object.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(x: 0, y: 0, width: object.width, height: object.height))
        } else if let group = ObjectGroup(object) {
            context.scaleBy(x: object.width / group.width, y: object.height / group.height)
            for child in group.children { place(child, alpha: 1, content: content, in: context) }
            if let id = group.inkAssetID, let url = content.url(of: id), let drawing = AssetCache.shared.drawing(at: url) {
                let ctm = context.ctm
                let scale = max(abs(ctm.a * ctm.d - ctm.b * ctm.c).squareRoot(), content.minimumInkScale, 0.1)
                drawInk(drawing, within: context.boundingBoxOfClipPath, scale: scale, in: context)
            }
        }
    }

    /// Ink is drawn as an image. Large areas are divided, because one image of a whiteboard would not
    /// fit into memory.
    private static func drawInk(_ drawing: PKDrawing, within clip: CGRect, scale: CGFloat, in context: CGContext) {
        let area = drawing.bounds.insetBy(dx: -2, dy: -2).intersection(clip)
        guard !area.isNull, !area.isEmpty else { return }
        let side = 4000 / scale
        for y in stride(from: area.minY, to: area.maxY, by: side) {
            for x in stride(from: area.minX, to: area.maxX, by: side) {
                autoreleasepool {
                    let part = CGRect(x: x, y: y, width: side, height: side).intersection(area)
                    guard !part.isEmpty, let image = inkImage(drawing, area: part, scale: scale) else { return }
                    context.saveGState()
                    // `draw(_:in:)` puts the image's top at maximum y, which is the bottom here.
                    context.translateBy(x: part.minX, y: part.maxY)
                    context.scaleBy(x: 1, y: -1)
                    context.draw(image, in: CGRect(origin: .zero, size: part.size))
                    context.restoreGState()
                }
            }
        }
    }

    /// Shown under the finger while an object is dragged.
    static func image(of object: CanvasObject, content: PageBackgroundContent, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(max(scale, 0.5), 2000 / max(object.width, object.height, 1))
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: object.width, height: object.height), format: format).image {
            draw(object, content: content, in: $0.cgContext)
        }
    }

    static func image(
        of objects: [CanvasObject], ink: PKDrawing, area: CGRect, content: PageBackgroundContent, scale: CGFloat
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(max(scale, 0.5), 2000 / max(area.width, area.height, 1))
        format.opaque = false
        return UIGraphicsImageRenderer(size: area.size, format: format).image { renderer in
            renderer.cgContext.translateBy(x: -area.minX, y: -area.minY)
            for object in objects { place(object, alpha: 1, content: content, in: renderer.cgContext) }
            drawInk(ink, within: area, scale: format.scale, in: renderer.cgContext)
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

    /// Draws the visible layers back to front, except the objects that `drawBackground` drew.
    /// - Parameter scale: pixels per point for the rasterized ink.
    static func drawLayers(
        _ layers: [Layer], drawings: [UUID: PKDrawing], content: PageBackgroundContent, clip: CGRect = .infinite, scale: CGFloat,
        in context: CGContext
    ) {
        let page = CGRect(x: 0, y: 0, width: content.size.width, height: content.size.height)
        for layer in layers where layer.isVisible {
            if layer.id != content.bottomLayer.id { drawObjects(of: layer, content: content, clip: clip, in: context) }
            guard let drawing = drawings[layer.id], !drawing.strokes.isEmpty else { continue }
            context.saveGState()
            context.setAlpha(layer.opacity)
            drawInk(drawing, within: page.intersection(clip), scale: scale, in: context)
            context.restoreGState()
        }
    }

    /// The part of a page worth showing: all of it, or on a whiteboard the used area.
    static func usedArea(of content: PageBackgroundContent, layers: [Layer], drawings: [UUID: PKDrawing]) -> CGRect {
        let page = CGRect(x: 0, y: 0, width: content.size.width, height: content.size.height)
        guard content.size.isBoard else { return page }
        var used = CGRect.null
        for layer in layers where layer.isVisible {
            for object in layer.objects { used = used.union(object.boundingBox) }
            if let drawing = drawings[layer.id], !drawing.strokes.isEmpty { used = used.union(drawing.bounds) }
        }
        if used.isNull { used = CGRect(x: page.midX - 300, y: page.midY - 300, width: 600, height: 600) }
        return used.insetBy(dx: -40, dy: -40).intersection(page).integral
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
        let area = usedArea(of: content, layers: layers, drawings: drawings)
        let factor = width / area.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let size = CGSize(width: width, height: max((area.height * factor).rounded(), 1))
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.scaleBy(x: factor, y: factor)
            context.translateBy(x: -area.minX, y: -area.minY)
            drawBackground(content, clip: area, in: context)
            drawLayers(layers, drawings: drawings, content: content, clip: area, scale: max(factor * scale, 0.5), in: context)
        }
    }
}
