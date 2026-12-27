import PencilKit

/// The PencilKit canvas of one page. Scrolling, zooming and undo belong to the notebook, so the
/// canvas's own versions are switched off.
final class InkCanvasView: PKCanvasView {
    /// PencilKit registers undo steps with the canvas it draws in, and pages are recycled while
    /// scrolling. `NotebookSession` keeps the history instead.
    override var undoManager: UndoManager? { nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        overrideUserInterfaceStyle = .light // Dark mode would invert the ink. Ink belongs to the paper.
        isScrollEnabled = false
        panGestureRecognizer.isEnabled = false
        pinchGestureRecognizer?.isEnabled = false
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        contentInset = .zero
        bouncesZoom = false
        scrollsToTop = false
        accessibilityIdentifier = "page-canvas"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows the part of the page inside `window` (scaled page coordinates) at `scale`. PencilKit
    /// then renders ink at the zoomed resolution instead of magnifying a bitmap.
    func show(window: CGRect, pageSize: CGSize, scale: CGFloat) {
        if zoomScale != scale || minimumZoomScale != scale || maximumZoomScale != scale {
            minimumZoomScale = min(scale, minimumZoomScale)
            maximumZoomScale = max(scale, maximumZoomScale)
            zoomScale = scale
            minimumZoomScale = scale
            maximumZoomScale = scale
        }
        if frame != window { frame = window }
        if contentSize != pageSize { contentSize = pageSize }
        if contentOffset != window.origin { contentOffset = window.origin }
    }
}
