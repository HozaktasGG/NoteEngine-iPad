import NoteEngineCore
import PencilKit
import UIKit

/// One page on screen: background, a live canvas for the active layer, and images of the layers below
/// and above it.
@MainActor
final class PageView: UIView {
    private(set) var page: Page?
    let canvas = InkCanvasView(frame: .zero)
    private let background = PageBackgroundView(frame: .zero)
    private let lowerLayers = UIImageView(frame: .zero)
    private let upperLayers = UIImageView(frame: .zero)
    private var otherDrawings: [UUID: PKDrawing] = [:]
    private var layerRendering: Task<Void, Never>?
    private var cover: UIView?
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

        background.layer.cornerRadius = 6
        background.layer.cornerCurve = .continuous
        background.clipsToBounds = true
        damageLabel.text = NoteEngineError.damagedDrawing.localizedDescription
        damageLabel.font = .preferredFont(forTextStyle: .footnote)
        damageLabel.textColor = .white
        damageLabel.backgroundColor = UIColor(HexColor(rgb: 0xB3303F))
        damageLabel.textAlignment = .center
        damageLabel.numberOfLines = 0
        damageLabel.isHidden = true
        for view in [background, lowerLayers, canvas, upperLayers, damageLabel] { addSubview(view) }
        canvas.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(page: Page, content: PageBackgroundContent, scale: Double) {
        let isNewPage = self.page?.id != page.id
        let isNewScale = self.scale != scale
        self.page = page
        self.scale = scale
        if isNewPage {
            canvasWindow = nil
            showOtherLayers([:])
        } else if isNewScale, !otherDrawings.isEmpty {
            renderOtherLayers()
        }
        background.show(content, scale: scale)
        canvas.alpha = page.activeLayer.isVisible ? page.activeLayer.opacity : 0
        accessibilityLabel = "Page"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        background.frame = bounds
        lowerLayers.frame = bounds
        upperLayers.frame = bounds
        cover?.frame = bounds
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

    // MARK: Other layers

    /// Shows the ink of the visible layers that are not being edited.
    func showOtherLayers(_ drawings: [UUID: PKDrawing]) {
        otherDrawings = drawings
        renderOtherLayers()
    }

    private func renderOtherLayers() {
        layerRendering?.cancel()
        guard let page, let active = page.layerIndex(of: page.activeLayerID) else { return }
        let drawings = otherDrawings.filter { !$0.value.strokes.isEmpty }
        let lower = page.layers[..<active].filter { $0.isVisible && drawings[$0.id] != nil }
        let upper = page.layers[(active + 1)...].filter { $0.isVisible && drawings[$0.id] != nil }
        guard !lower.isEmpty || !upper.isEmpty else {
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
                [lower, upper].map { Self.image(of: $0, drawings: drawings, size: size, resolution: resolution) }
            }.value
            guard !Task.isCancelled, let self else { return }
            lowerLayers.image = images[0]
            upperLayers.image = images[1]
            removeCover()
        }
    }

    private nonisolated static func image(
        of layers: [Layer], drawings: [UUID: PKDrawing], size: PageSize, resolution: Double
    ) -> UIImage? {
        guard !layers.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = resolution
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: size.width, height: size.height), format: format).image { renderer in
            PageRenderer.drawInk(layers: layers, drawings: drawings, size: size, scale: resolution, in: renderer.cgContext)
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
