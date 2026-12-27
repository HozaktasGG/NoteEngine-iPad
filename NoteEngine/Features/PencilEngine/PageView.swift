import NoteEngineCore
import PencilKit
import UIKit

/// One page on screen: background, ink of inactive layers, and a live canvas for the active layer.
@MainActor
final class PageView: UIView {
    private(set) var page: Page?
    let canvas = InkCanvasView(frame: .zero)
    private let background = PageBackgroundView(frame: .zero)
    private let otherLayers = UIImageView(frame: .zero)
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
        for view in [background, otherLayers, canvas, damageLabel] { addSubview(view) }
        canvas.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(page: Page, content: PageBackgroundContent, scale: Double) {
        let isNewPage = self.page?.id != page.id || self.page?.activeLayerID != page.activeLayerID
        self.page = page
        self.scale = scale
        if isNewPage {
            canvasWindow = nil
            otherLayers.image = nil
        }
        background.show(content, scale: scale)
        canvas.alpha = page.activeLayer.isVisible ? page.activeLayer.opacity : 0
        accessibilityLabel = "Page"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        background.frame = bounds
        otherLayers.frame = bounds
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

    /// Ink of visible layers other than the active one. Phase 1 creates single-layer pages, but
    /// documents may contain more and must be shown completely.
    func showOtherLayers(_ drawings: [UUID: PKDrawing]) {
        guard let page else { return }
        let others = page.layers.filter { $0.id != page.activeLayerID && $0.isVisible && drawings[$0.id] != nil }
        guard !others.isEmpty else {
            otherLayers.image = nil
            return
        }
        let size = CGSize(width: page.size.width, height: page.size.height)
        otherLayers.image = UIGraphicsImageRenderer(size: size).image { renderer in
            PageRenderer.drawInk(layers: others, drawings: drawings, size: page.size, scale: 2, in: renderer.cgContext)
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
