import NoteEngineCore
import PencilKit
import UIKit

/// One page on screen: background, a live canvas for the active layer, and images of the layers below
/// and above it.
@MainActor
final class PageView: UIView {
    private(set) var page: Page?
    let canvas = InkCanvasView(frame: .zero)
    /// Plain paper colour. A tiled layer does not show a background colour of its own, so without this
    /// the page would be black wherever tiles are still being drawn.
    private let paper = UIView(frame: .zero)
    private let background = PageBackgroundView(frame: .zero)
    private let lowerLayers = UIImageView(frame: .zero)
    private let upperLayers = UIImageView(frame: .zero)
    private var otherDrawings: [UUID: PKDrawing] = [:]
    private var layerRendering: Task<Void, Never>?
    private var cover: UIView?
    private var content: PageBackgroundContent?
    let objects = ObjectEditingView(frame: .zero)
    let region = RegionSelectionView(frame: .zero)
    private let damageLabel = UILabel()
    private var canvasWindow: CGRect?
    private var scale = 1.0
    private var isUsingTool = false
    /// The drawing last handed to or received from the session; the base for the next undo step.
    private var committedDrawing = PKDrawing()

    /// Reports a finished edit: layer, new drawing, previous drawing.
    var onEdit: ((UUID, PKDrawing, PKDrawing) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 3)

        for view in [paper, background] {
            view.layer.cornerRadius = 6
            view.layer.cornerCurve = .continuous
            view.clipsToBounds = true
        }
        paper.isUserInteractionEnabled = false
        damageLabel.text = NoteEngineError.damagedDrawing.localizedDescription
        damageLabel.font = .preferredFont(forTextStyle: .footnote)
        damageLabel.textColor = .white
        damageLabel.backgroundColor = UIColor(HexColor(rgb: 0xB3303F))
        damageLabel.textAlignment = .center
        damageLabel.numberOfLines = 0
        damageLabel.isHidden = true
        for view in [paper, background, lowerLayers, canvas, upperLayers, objects, region, damageLabel] { addSubview(view) }
        canvas.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(page: Page, content: PageBackgroundContent, scale: Double) {
        let isNewPage = self.page?.id != page.id
        let isNewScale = self.scale != scale
        self.page = page
        self.content = content
        self.scale = scale
        if isNewPage {
            canvasWindow = nil
            showOtherLayers([:])
        } else if isNewScale, !otherDrawings.isEmpty {
            renderOtherLayers()
        }
        paper.backgroundColor = content.baseColor
        background.show(content, scale: scale)
        canvas.alpha = page.activeLayer.isVisible ? page.activeLayer.opacity : 0
        accessibilityLabel = "Page"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        paper.frame = bounds
        background.frame = bounds
        lowerLayers.frame = bounds
        upperLayers.frame = bounds
        cover?.frame = bounds
        objects.frame = bounds
        region.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 6).cgPath
        damageLabel.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 40)
    }

    /// - Parameter visible: visible part of this page in its own coordinates.
    func updateCanvas(visible: CGRect, viewport: CGSize) {
        let window = CanvasWindow.frame(page: bounds.size, visible: visible, viewport: viewport, current: canvasWindow)
        canvasWindow = window
        canvas.show(window: window, pageSize: bounds.size, scale: scale)
    }

    /// Replaces the shown ink without reporting it as an edit.
    func setDrawing(_ drawing: PKDrawing, isEditable: Bool) {
        // Set first: if PencilKit reports the assignment as a change, it equals this and is ignored.
        committedDrawing = drawing
        canvas.drawing = drawing
        canvas.isUserInteractionEnabled = isEditable
        damageLabel.isHidden = true
    }

    func showDamage() {
        setDrawing(PKDrawing(), isEditable: false)
        damageLabel.isHidden = false
    }

    // MARK: Modes

    /// Decides who gets the touches: the ink canvas, the objects or the selection of an area.
    func show(_ mode: CanvasMode, selectedObject: UUID?) {
        guard let page, let content else { return }
        objects.isHidden = mode != .objects
        objects.configure(page: page, content: content, scale: scale, selectedID: mode == .objects ? selectedObject : nil)
        region.isHidden = mode != .region || page.background.pdfAssetID == nil
        region.scale = scale
        if region.isHidden { region.clear() }
    }

    // MARK: Other layers

    /// Shows the ink of the visible layers that are not being edited.
    func showOtherLayers(_ drawings: [UUID: PKDrawing]) {
        otherDrawings = drawings
        renderOtherLayers()
    }

    private func renderOtherLayers() {
        layerRendering?.cancel()
        guard let page, let content, let active = page.layerIndex(of: page.activeLayerID) else { return }
        let drawings = otherDrawings.filter { !$0.value.strokes.isEmpty }
        func isDrawn(_ layer: Layer) -> Bool {
            layer.isVisible && (drawings[layer.id] != nil || (!layer.objects.isEmpty && layer.id != content.bottomLayer.id))
        }
        let lower = page.layers[..<active].filter(isDrawn)
        let upper = page.layers[(active + 1)...].filter(isDrawn)
        // The ink of the active layer is on the canvas; its objects belong right below.
        let activeObjects = active > 0 && isDrawn(page.activeLayer) && !page.activeLayer.objects.isEmpty ? page.activeLayer : nil
        guard !lower.isEmpty || !upper.isEmpty || activeObjects != nil else {
            lowerLayers.image = nil
            upperLayers.image = nil
            removeCover()
            return
        }
        let size = page.size
        // Sharp at the current zoom, but at most eight million pixels (32 MB) per image.
        let resolution = min(scale * Double(traitCollection.displayScale), (8_000_000 / (size.width * size.height)).squareRoot())
        layerRendering = Task { [weak self] in
            let images = await Task.detached(priority: .userInitiated) {
                [
                    Self.image(of: lower, objectsOf: activeObjects, drawings: drawings, content: content, resolution: resolution),
                    Self.image(of: upper, objectsOf: nil, drawings: drawings, content: content, resolution: resolution),
                ]
            }.value
            guard !Task.isCancelled, let self else { return }
            lowerLayers.image = images[0]
            upperLayers.image = images[1]
            removeCover()
        }
    }

    private nonisolated static func image(
        of layers: [Layer], objectsOf top: Layer?, drawings: [UUID: PKDrawing], content: PageBackgroundContent, resolution: Double
    ) -> UIImage? {
        guard !layers.isEmpty || top != nil else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = resolution
        format.opaque = false
        let size = CGSize(width: content.size.width, height: content.size.height)
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            PageRenderer.drawLayers(layers, drawings: drawings, content: content, scale: resolution, in: renderer.cgContext)
            if let top { PageRenderer.drawObjects(of: top, content: content, in: renderer.cgContext) }
        }
    }

    /// Switching layers moves ink from the canvas into an image, which takes a moment to draw. Until
    /// then a snapshot stays on top, so that nothing flickers.
    func coverUntilLayersAreDrawn() {
        removeCover()
        guard window != nil, let snapshot = snapshotView(afterScreenUpdates: false) else { return }
        snapshot.isUserInteractionEnabled = false
        snapshot.frame = bounds
        addSubview(snapshot)
        cover = snapshot
    }

    private func removeCover() {
        cover?.removeFromSuperview()
        cover = nil
    }

    // MARK: Search results

    /// Marks areas, given in page coordinates, and fades the mark out.
    func mark(_ areas: [CGRect]) {
        for area in areas {
            let view = UIView(frame: area.applying(CGAffineTransform(scaleX: scale, y: scale)).insetBy(dx: -3, dy: -3))
            view.backgroundColor = UIColor(HexColor(rgb: 0xF5B942)).withAlphaComponent(0.45)
            view.layer.cornerRadius = 4
            view.isUserInteractionEnabled = false
            addSubview(view)
            UIView.animate(withDuration: 0.8, delay: 2, options: []) { view.alpha = 0 } completion: { _ in view.removeFromSuperview() }
        }
    }
}

/// `PKCanvasViewDelegate` includes `UIScrollViewDelegate`. The delegate must therefore not be the
/// object that manages the notebook's scroll view, or every canvas would drive the notebook.
extension PageView: PKCanvasViewDelegate {
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { isUsingTool = true }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        isUsingTool = false
        commitEdits()
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        // An eraser reports many changes per gesture; together they are one undo step.
        if !isUsingTool { commitEdits() }
    }

    /// Hands changed ink to the session. Also called before the view is recycled.
    func commitEdits() {
        guard let layerID = page?.activeLayerID, canvas.isUserInteractionEnabled else { return }
        let drawing = canvas.drawing, previous = committedDrawing
        guard drawing != previous else { return }
        committedDrawing = drawing
        onEdit?(layerID, drawing, previous)
    }
}
