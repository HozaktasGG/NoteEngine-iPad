import NoteEngineCore
import PencilKit
import UIKit

/// Scrolls and zooms a notebook and keeps canvases only for the pages near the viewport.
///
/// Zooming works in two steps. While the fingers move, UIKit magnifies the existing views. When they
/// lift, the layout is rebuilt at the new scale and the magnification reset, so paper, PDF and ink
/// are all rendered sharply and the canvases keep a bounded size.
final class NotebookCanvasController: UIViewController {
    private static let scaleRange = 0.25...6.0
    /// Pages this far outside the viewport (in viewport heights) are kept ready.
    private static let overscan = 0.5

    private let session: NotebookSession
    private var tools: ToolSettings
    private var allowsFingerDrawing: Bool
    /// Changes to the selected tool made with Apple Pencil gestures.
    var onToolsChange: ((ToolSettings) -> Void)?
    /// A touch anywhere on the canvas, for choosing the active half of a split workspace.
    var onTouch: (() -> Void)?
    var onOpenSource: ((PDFClip) -> Void)?
    private var isSelectingRegion = false
    private var selectedObject: UUID?

    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private var layout = PageLayout(pageSizes: [], scale: 1, viewportWidth: 0)
    private var pageViews: [UUID: PageView] = [:]
    private var reusablePageViews: [PageView] = []
    private var laidOutSize = CGSize.zero
    private var isApplyingLayout = false
    private var isPinching = false

    init(session: NotebookSession, tools: ToolSettings, allowsFingerDrawing: Bool) {
        self.session = session
        self.tools = tools
        self.allowsFingerDrawing = allowsFingerDrawing
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The system's three-finger gestures act on the first responder. This controller must not be it,
    /// because iPadOS then opens the keyboard together with any toolbar menu. It handles the undo and
    /// redo swipes itself instead.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    // MARK: Setup

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scrollView.delegate = self
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.delaysContentTouches = false
        scrollView.accessibilityIdentifier = "notebook-scroll"
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        view.addInteraction(pencil)
        addUndoSwipe(.left, action: #selector(undoSwiped))
        addUndoSwipe(.right, action: #selector(redoSwiped))
        let touch = TouchDownRecognizer { [weak self] in self?.onTouch?() }
        view.addGestureRecognizer(touch)
        applyInputMode()
        session.canvas = self
    }

    private func addUndoSwipe(_ direction: UISwipeGestureRecognizer.Direction, action: Selector) {
        let swipe = UISwipeGestureRecognizer(target: self, action: action)
        swipe.direction = direction
        swipe.numberOfTouchesRequired = 3
        view.addGestureRecognizer(swipe)
    }

    @objc private func undoSwiped() { session.undo() }
    @objc private func redoSwiped() { session.redo() }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = scrollView.bounds.size
        guard size != laidOutSize, size.width > 0, size.height > 0 else { return }
        let isFirstLayout = laidOutSize == .zero
        let wasFittingWidth = isFirstLayout || isFittingWidth
        let anchor = isFirstLayout ? nil : topAnchor()
        laidOutSize = size

        if isFirstLayout, let saved = session.viewport {
            // The window may have a different width than when this notebook was last on screen.
            applyLayout(scale: saved.fitsWidth ? fitWidthScale(for: size.width) : saved.scale, anchor: saved.anchor, at: .zero)
        } else if let anchor {
            // Rotation, window resize or a collapsed sidebar: keep the reading position, and keep
            // filling the width if the page did so before.
            let scale = wasFittingWidth ? fitWidthScale(for: size.width) : layout.scale
            applyLayout(scale: scale, anchor: anchor, at: .zero)
        } else {
            applyLayout(scale: fitWidthScale(for: size.width), anchor: nil, at: .zero)
            scroll(toPage: session.currentPageIndex, animated: false)
        }
    }

    func update(tools: ToolSettings, allowsFingerDrawing: Bool, isSelectingRegion: Bool) {
        let oldMode = mode
        self.isSelectingRegion = isSelectingRegion
        if self.tools != tools {
            self.tools = tools
            let tool = InkTools.tool(for: tools)
            for pageView in pageViews.values { pageView.canvas.tool = tool }
        }
        if mode != oldMode { selectObject(nil) }
        if self.allowsFingerDrawing != allowsFingerDrawing {
            self.allowsFingerDrawing = allowsFingerDrawing
            applyInputMode()
        }
    }

    private var mode: CanvasMode { isSelectingRegion ? .region : tools.selected == .objects ? .objects : .ink }

    private func selectObject(_ id: UUID?) {
        selectedObject = id
        for pageView in pageViews.values { pageView.show(mode, selectedObject: id) }
    }

    private func applyInputMode() {
        // With finger drawing on, one finger draws and two fingers scroll. Pencil never scrolls.
        scrollView.panGestureRecognizer.minimumNumberOfTouches = allowsFingerDrawing ? 2 : 1
        scrollView.panGestureRecognizer.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.indirectPointer.rawValue),
        ]
        for pageView in pageViews.values { pageView.canvas.drawingPolicy = drawingPolicy }
    }

    private var drawingPolicy: PKCanvasViewDrawingPolicy { allowsFingerDrawing ? .anyInput : .pencilOnly }

    // MARK: Layout

    private var pages: [Page] { session.document.pages }

    private func fitWidthScale(for width: CGFloat) -> Double {
        clamp(PageLayout.fitWidthScale(pageSizes: pages.map(\.size), viewportWidth: width))
    }

    private var isFittingWidth: Bool { abs(layout.scale - fitWidthScale(for: laidOutSize.width)) < 0.001 }

    private func clamp(_ scale: Double) -> Double {
        min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }

    private func topAnchor() -> PageLayout.Anchor { layout.anchor(at: scrollView.contentOffset) }

    private func centerAnchor() -> PageLayout.Anchor {
        layout.anchor(at: CGPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY))
    }

    /// Rebuilds the layout.
    /// - Parameters:
    ///   - anchor: content position to keep in place
    ///   - viewportPoint: where in the viewport the anchor should be
    private func applyLayout(scale: Double, anchor: PageLayout.Anchor?, at viewportPoint: CGPoint) {
        isApplyingLayout = true
        let scale = clamp(scale)
        layout = PageLayout(pageSizes: pages.map(\.size), scale: scale, viewportWidth: scrollView.bounds.width)

        scrollView.minimumZoomScale = min(1, scrollView.minimumZoomScale)
        scrollView.maximumZoomScale = max(1, scrollView.maximumZoomScale)
        scrollView.zoomScale = 1
        scrollView.minimumZoomScale = Self.scaleRange.lowerBound / scale
        scrollView.maximumZoomScale = Self.scaleRange.upperBound / scale
        contentView.frame = CGRect(origin: .zero, size: layout.contentSize)
        scrollView.contentSize = layout.contentSize
        if let anchor {
            let point = layout.point(for: anchor)
            scrollView.contentOffset = clampedOffset(
                CGPoint(x: point.x - viewportPoint.x, y: point.y - viewportPoint.y))
        } else {
            scrollView.contentOffset = clampedOffset(scrollView.contentOffset)
        }
        isApplyingLayout = false
        if session.scale != scale { session.scale = scale }
        updateVisiblePages()
    }

    private func clampedOffset(_ offset: CGPoint) -> CGPoint {
        let maximumX = max(layout.contentSize.width - scrollView.bounds.width, 0)
        let maximumY = max(layout.contentSize.height - scrollView.bounds.height, 0)
        return CGPoint(x: min(max(offset.x, 0), maximumX), y: min(max(offset.y, 0), maximumY))
    }

    private func updateVisiblePages() {
        guard !isApplyingLayout, laidOutSize != .zero else { return }
        // During a pinch the content is magnified; convert the viewport back to layout coordinates.
        let zoom = scrollView.zoomScale
        let bounds = scrollView.bounds
        let visible = CGRect(
            x: bounds.minX / zoom, y: bounds.minY / zoom, width: bounds.width / zoom, height: bounds.height / zoom)
        let range = layout.pages(in: visible, overscan: Double(visible.height) * Self.overscan)
        let pages = pages
        guard range.upperBound <= pages.count else { return }

        let wanted = Set(pages[range].map(\.id))
        for (id, pageView) in pageViews where !wanted.contains(id) {
            pageView.commitEdits()
            pageViews[id] = nil
            pageView.removeFromSuperview()
            if reusablePageViews.count < 3 { reusablePageViews.append(pageView) }
        }
        for index in range {
            let page = pages[index]
            let pageView: PageView
            if let existing = pageViews[page.id] {
                pageView = existing
                if existing.page != page || existing.frame != layout.frames[index] { show(page, at: index, in: existing) }
            } else {
                pageView = reusablePageViews.popLast() ?? makePageView()
                pageViews[page.id] = pageView
                contentView.addSubview(pageView)
                show(page, at: index, in: pageView)
                loadInk(of: page, into: pageView)
            }
            // Canvases are not resized in the middle of a pinch; the layout is about to be rebuilt.
            if !isPinching {
                pageView.updateCanvas(
                    visible: visible.offsetBy(dx: -pageView.frame.minX, dy: -pageView.frame.minY), viewport: bounds.size)
            }
        }

        let current = layout.page(at: Double(visible.midY))
        if session.currentPageIndex != current { session.currentPageIndex = current }
        session.releaseInk(exceptPages: wanted)
        if !isPinching { session.viewport = (topAnchor(), layout.scale, isFittingWidth) }
    }

    private func makePageView() -> PageView {
        let pageView = PageView(frame: .zero)
        pageView.onEdit = { [session] layerID, drawing, previous in
            session.commit(drawing, for: layerID, replacing: previous)
        }
        pageView.objects.onSelect = { [weak self] id in self?.selectObject(id) }
        pageView.objects.onChange = { [weak self, weak pageView] object in
            guard let page = pageView?.page else { return }
            self?.session.updateObject(object, onPage: page.id)
        }
        pageView.objects.onAction = { [weak self, weak pageView] action, object in
            guard let self, let page = pageView?.page else { return }
            switch action {
            case .delete:
                selectObject(nil)
                session.deleteObject(object.id, onPage: page.id)
            case .duplicate:
                if let copy = session.duplicateObject(object.id, onPage: page.id) { selectObject(copy) }
            case .openSource:
                if let clip = PDFClip(object) { onOpenSource?(clip) }
            }
        }
        pageView.region.onSelect = { [weak self, weak pageView] rect in
            guard let page = pageView?.page else { return }
            self?.session.selectedRegion = PageRegion(pageID: page.id, rect: rect)
        }
        return pageView
    }

    private func show(_ page: Page, at index: Int, in pageView: PageView) {
        let previous = pageView.page?.id == page.id ? pageView.page : nil
        let hasNewActiveLayer = previous.map { $0.activeLayerID != page.activeLayerID } ?? false
        let hasChangedLayers = hasNewActiveLayer || previous.map { $0.layers != page.layers } ?? false
        if hasNewActiveLayer {
            pageView.commitEdits()
            pageView.coverUntilLayersAreDrawn()
        }
        pageView.frame = layout.frames[index]
        pageView.configure(page: page, content: session.backgroundContent(of: page), scale: layout.scale)
        pageView.canvas.tool = InkTools.tool(for: tools)
        pageView.canvas.drawingPolicy = drawingPolicy
        pageView.show(mode, selectedObject: selectedObject)
        pageView.layoutIfNeeded()
        if hasChangedLayers { loadInk(of: page, into: pageView) }
    }

    private func loadInk(of page: Page, into pageView: PageView) {
        let layerID = page.activeLayerID
        // Ink that cannot be seen must not be changed by accident.
        let isEditable = !page.activeLayer.isLocked && page.activeLayer.isVisible
        if let drawing = session.cachedDrawing(for: layerID) {
            pageView.setDrawing(drawing, isEditable: isEditable)
        } else {
            // Not editable until loaded: a stroke on a page that only looks empty would replace its ink.
            pageView.setDrawing(PKDrawing(), isEditable: false)
            Task { [weak self, weak pageView] in
                guard let self else { return }
                let drawing = await self.session.drawing(for: layerID)
                guard let pageView, pageView.page?.id == page.id, pageView.page?.activeLayerID == layerID,
                      self.pageViews[page.id] === pageView else { return }
                if let drawing {
                    pageView.setDrawing(drawing, isEditable: isEditable)
                } else {
                    pageView.showDamage()
                }
            }
        }
        guard page.layers.count > 1 else { return pageView.showOtherLayers([:]) }
        Task { [weak self, weak pageView] in
            guard let drawings = await self?.session.visibleInk(of: page) else { return }
            if pageView?.page?.id == page.id { pageView?.showOtherLayers(drawings) }
        }
    }
}

// MARK: - Scrolling and zooming

extension NotebookCanvasController: UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { updateVisiblePages() }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !isApplyingLayout else { return }
        session.scale = layout.scale * Double(scrollView.zoomScale)
        // Keep content that has become narrower than the viewport centred.
        let width = layout.contentSize.width * scrollView.zoomScale
        contentView.center.x = max(width, scrollView.bounds.width) / 2
        updateVisiblePages()
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { isPinching = true }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with contentView: UIView?, atScale zoom: CGFloat) {
        isPinching = false
        guard !isApplyingLayout, zoom != 1 else { return updateVisiblePages() }
        let center = CGPoint(x: scrollView.bounds.width / 2, y: scrollView.bounds.height / 2)
        let anchor = layout.anchor(at: self.contentView.convert(center, from: view))
        applyLayout(scale: layout.scale * Double(zoom), anchor: anchor, at: center)
    }
}

// MARK: - Commands from toolbar and page strip

extension NotebookCanvasController: CanvasControlling {
    func inkDidChange(in layerID: UUID) {
        for (pageID, pageView) in pageViews {
            guard let page = pages.first(where: { $0.id == pageID }), page.layers.contains(where: { $0.id == layerID }) else { continue }
            loadInk(of: page, into: pageView)
        }
    }

    func structureDidChange() {
        guard laidOutSize != .zero else { return }
        applyLayout(scale: layout.scale, anchor: nil, at: .zero)
    }

    func scroll(toPage index: Int, animated: Bool) {
        guard layout.frames.indices.contains(index) else { return }
        let target = clampedOffset(CGPoint(
            x: layout.frames[index].midX - scrollView.bounds.width / 2, y: layout.frames[index].minY - 24))
        // Animating across hundreds of pages would create and discard a canvas for each of them.
        let isNear = abs(target.y - scrollView.contentOffset.y) < scrollView.bounds.height * 3
        scrollView.setContentOffset(target, animated: animated && isNear && !UIAccessibility.isReduceMotionEnabled)
    }

    func reveal(_ areas: [CGRect], onPage index: Int) {
        guard layout.frames.indices.contains(index), let first = areas.first else { return }
        let frame = layout.frames[index]
        scrollView.setContentOffset(
            clampedOffset(CGPoint(
                x: frame.minX + first.midX * layout.scale - scrollView.bounds.width / 2,
                y: frame.minY + first.midY * layout.scale - scrollView.bounds.height / 3)),
            animated: false)
        updateVisiblePages()
        pageViews[pages[index].id]?.mark(areas)
    }

    func zoom(by factor: Double) {
        let center = CGPoint(x: scrollView.bounds.width / 2, y: scrollView.bounds.height / 2)
        applyLayout(scale: layout.scale * factor, anchor: centerAnchor(), at: center)
    }

    func zoomToFitWidth() {
        applyLayout(scale: fitWidthScale(for: scrollView.bounds.width), anchor: topAnchor(), at: .zero)
    }

    func zoomToFitPage() {
        guard !pages.isEmpty else { return }
        let index = session.currentPageIndex
        applyLayout(
            scale: PageLayout.fitPageScale(page: session.currentPage.size, viewport: scrollView.bounds.size),
            anchor: nil, at: .zero)
        scroll(toPage: index, animated: false)
    }
}

// MARK: - Apple Pencil double tap and squeeze

extension NotebookCanvasController: UIPencilInteractionDelegate {
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        perform(UIPencilInteraction.preferredTapAction)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { perform(UIPencilInteraction.preferredSqueezeAction) }
    }

    /// Follows the choice in Settings › Apple Pencil. Palette actions have no counterpart yet and
    /// are ignored.
    private func perform(_ action: UIPencilPreferredAction) {
        var changed = tools
        switch action {
        case .switchEraser: changed.toggleEraser()
        case .switchPrevious: changed.switchToPrevious()
        default: return
        }
        onToolsChange?(changed)
    }
}
