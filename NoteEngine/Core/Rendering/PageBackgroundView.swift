import NoteEngineCore
import UIKit

/// Shows paper or a PDF page at any zoom. `CATiledLayer` renders only the tiles on screen, on
/// background threads, so a page at 400 % does not need a page-sized bitmap.
final class PageBackgroundView: UIView {
    override class var layerClass: AnyClass { TiledLayer.self }
    private var tiledLayer: TiledLayer { layer as! TiledLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false // Tiles that are not drawn yet show the paper colour instead of black.
        tiledLayer.levelsOfDetail = 1
        tiledLayer.levelsOfDetailBias = 0
        NotificationCenter.default.addObserver(
            self, selector: #selector(annotationsDidLoad), name: PDFAnnotationOverlay.didLoad, object: nil)
    }

    @objc private func annotationsDidLoad(_ notification: Notification) {
        guard let url = notification.object as? URL, tiledLayer.state?.content.pdfURL == url else { return }
        tiledLayer.setNeedsDisplay()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ content: PageBackgroundContent, scale: Double) {
        let state = TiledLayer.State(content: content, scale: scale)
        guard let previous = tiledLayer.state, previous.scale == scale, previous.content.isSamePage(as: content) else {
            return showNewPage(state)
        }
        guard previous != state else { return }
        // Only objects changed. Redraw where they are and were, so the rest of the page stays still.
        tiledLayer.state = state
        for object in previous.content.bottomLayer.objects + content.bottomLayer.objects {
            let reach = hypot(object.width, object.height) / 2 + 2
            tiledLayer.setNeedsDisplay(CGRect(
                x: (object.x + object.width / 2 - reach) * scale, y: (object.y + object.height / 2 - reach) * scale,
                width: reach * 2 * scale, height: reach * 2 * scale))
        }
    }

    private func showNewPage(_ state: TiledLayer.State) {
        tiledLayer.state = state
        let content = state.content
        backgroundColor = content.baseColor
        tiledLayer.contents = nil
        tiledLayer.setNeedsDisplay()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { return }
        contentScaleFactor = window.screen.scale
        tiledLayer.tileSize = CGSize(width: 512 * contentScaleFactor, height: 512 * contentScaleFactor)
    }

    private final class TiledLayer: CATiledLayer {
        struct State: Equatable { let content: PageBackgroundContent; let scale: Double }

        /// Written on the main thread, read by the tile threads.
        private let lock = NSLock()
        private var storedState: State?
        var state: State? {
            get { lock.withLock { storedState } }
            set { lock.withLock { storedState = newValue } }
        }

        override init() { super.init() }
        override init(layer: Any) {
            super.init(layer: layer)
            state = (layer as? TiledLayer)?.state
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override class func fadeDuration() -> CFTimeInterval { 0 }

        override func draw(in context: CGContext) {
            guard let state else { return }
            context.scaleBy(x: state.scale, y: state.scale)
            PageRenderer.drawBackground(state.content, clip: context.boundingBoxOfClipPath, in: context)
        }
    }
}
