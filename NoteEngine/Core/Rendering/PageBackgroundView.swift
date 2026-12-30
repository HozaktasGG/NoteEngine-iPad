import NoteEngineCore
import UIKit
import os

let tileLog = OSAllocatedUnfairLock(initialState: [(Double, CGRect)]())

/// Lies below the tiles: the whole page as one small image. The system drops tiles when memory gets
/// tight and draws them again later, and at a new zoom all are new. Until then the page is a little
/// soft instead of empty.
final class PagePreviewView: UIImageView {
    private var content: PageBackgroundContent?
    private var rendering: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(
            self, selector: #selector(annotationsDidLoad), name: PDFAnnotationOverlay.didLoad, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func annotationsDidLoad(_ notification: Notification) {
        if let url = notification.object as? URL, content?.pdfURL == url { render() }
    }

    func show(_ content: PageBackgroundContent) {
        guard content != self.content else { return }
        backgroundColor = .magenta
        if self.content?.isSamePage(as: content) != true { image = nil }
        self.content = content
        render()
    }

    private func render() {
        rendering?.cancel()
        return
        // A whiteboard is so large that a small image of it would show nothing.
        guard let content, !content.size.isBoard else { return }
        rendering = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                let size = content.size
                let scale = min((1_000_000 / (size.width * size.height)).squareRoot(), 2)
                return PageRenderer.image(of: content, layers: [], drawings: [:], width: size.width, scale: scale)
            }.value
            if !Task.isCancelled { self?.image = image }
        }
    }
}

/// Shows paper or a PDF page at any zoom. `CATiledLayer` renders only the tiles on screen, on
/// background threads, so a page at 400 % does not need a page-sized bitmap.
final class PageBackgroundView: UIView {
    override class var layerClass: AnyClass { TiledLayer.self }
    private var tiledLayer: TiledLayer { layer as! TiledLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false // Tiles that are not drawn yet let the paper behind this view show through.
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
            let area = object.boundingBox.insetBy(dx: -2, dy: -2)
            tiledLayer.setNeedsDisplay(area.applying(CGAffineTransform(scaleX: scale, y: scale)))
        }
    }

    private func showNewPage(_ state: TiledLayer.State) {
        tiledLayer.state = state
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
            tileLog.withLock { $0.append((CACurrentMediaTime(), context.boundingBoxOfClipPath)) }
            context.scaleBy(x: state.scale, y: state.scale)
            PageRenderer.drawBackground(state.content, clip: context.boundingBoxOfClipPath, in: context)
        }
    }
}
