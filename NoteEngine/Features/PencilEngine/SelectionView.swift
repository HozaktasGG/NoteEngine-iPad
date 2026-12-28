import NoteEngineCore
import PencilKit
import UIKit

enum CanvasMode { case ink, select, region }

/// Covers a page while the selection tool is active: draw a loop or tap to select, drag to move,
/// corners to resize. The document changes once, when the finger lifts, so that a drag is one undo step.
final class SelectionView: UIView {
    enum Action {
        case copy, duplicate, delete, group, ungroup
        case openSource(PDFClip)
        case recolor(HexColor)
        case toLayer(UUID)
        case align(SelectionGeometry.Alignment)
        case distribute(horizontally: Bool)
    }

    var onSelect: ((PageSelection?) -> Void)?
    /// A single object keeps its own frame, including rotation.
    var onChange: ((CanvasObject) -> Void)?
    var onTransform: ((CGRect, CGRect) -> Void)?
    var onAction: ((Action) -> Void)?

    private var engine: SelectionEngine?
    private var content: PageBackgroundContent?
    private var scale = 1.0
    private var filter = SelectionFilter()
    private var selection: PageSelection?
    private var swatches: [HexColor] = []
    /// What is dragged and resized: the selected object, or a stand-in with the frame of the selection.
    private var handleObject: CanvasObject?

    private let frameView = SelectionFrame(frame: .zero)
    private let ghost = UIImageView(frame: .zero)
    private let bar = UIStackView()
    private let loop = CAShapeLayer()
    private var loopPoints: [CGPoint] = []
    private var loopGesture: UIPanGestureRecognizer!

    private static let accent = UIColor(HexColor(rgb: 0x8B75FF))

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        accessibilityIdentifier = "selection-page"
        loop.fillColor = Self.accent.withAlphaComponent(0.12).cgColor
        loop.strokeColor = Self.accent.cgColor
        loop.lineWidth = 2
        loop.lineDashPattern = [7, 5]
        layer.addSublayer(loop)

        frameView.layer.borderWidth = 2
        frameView.layer.borderColor = Self.accent.cgColor
        frameView.isAccessibilityElement = true
        frameView.accessibilityIdentifier = "selected-object"
        ghost.alpha = 0.75
        ghost.isHidden = true
        ghost.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        frameView.addSubview(ghost)
        addSubview(frameView)

        bar.backgroundColor = UIColor(HexColor(rgb: 0x222532))
        bar.layer.cornerRadius = 10
        bar.isLayoutMarginsRelativeArrangement = true
        bar.layoutMargins = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        addSubview(bar)

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        loopGesture = pan(#selector(looped))
        addGestureRecognizer(loopGesture)
        frameView.addGestureRecognizer(pan(#selector(moved)))
        for (corner, handle) in frameView.handles {
            let gesture = CornerPan(target: self, action: #selector(resized))
            gesture.corner = corner
            gesture.maximumNumberOfTouches = 1
            gesture.delegate = self
            handle.addGestureRecognizer(gesture)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func pan(_ action: Selector) -> UIPanGestureRecognizer {
        let gesture = UIPanGestureRecognizer(target: self, action: action)
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = self
        return gesture
    }

    func configure(
        page: Page, content: PageBackgroundContent, scale: Double, drawings: [UUID: PKDrawing], filter: SelectionFilter,
        selection: PageSelection?, allowsFinger: Bool, swatches: [HexColor]
    ) {
        let engine = SelectionEngine(page: page, drawings: drawings)
        self.engine = engine
        self.content = content
        self.scale = scale
        self.filter = filter
        self.selection = selection
        self.swatches = swatches
        // As with writing: without finger drawing, fingers scroll and the Pencil selects.
        loopGesture.allowedTouchTypes = ([.pencil] + (allowsFinger ? [.direct, .indirectPointer] : []) as [UITouch.TouchType])
            .map { NSNumber(value: $0.rawValue) }
        if let selection {
            if let id = selection.singleObject {
                handleObject = page.object(id)
            } else {
                handleObject = engine.bounds(of: selection).map {
                    CanvasObject(type: "selection", x: $0.minX, y: $0.minY, width: $0.width, height: $0.height)
                }
            }
        } else {
            handleObject = nil
        }
        if handleObject != nil { fillBar() }
        place()
    }

    // MARK: Bar

    private func fillBar() {
        guard let selection, let engine else { return }
        bar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let single = selection.singleObject.flatMap(engine.page.object)
        if let clip = single.flatMap(PDFClip.init) {
            let source = button("Go to source", "arrow.uturn.backward.square", .openSource(clip))
            source.accessibilityValue = "\(clip.sourceTitle), page \(clip.sourcePageNumber)"
            bar.addArrangedSubview(source)
        }
        bar.addArrangedSubview(button("Copy selection", "doc.on.doc", .copy))
        bar.addArrangedSubview(button("Duplicate object", "plus.square.on.square", .duplicate))
        if selection.hasInk {
            bar.addArrangedSubview(menuButton("Change color", "paintpalette", UIMenu(title: "Ink color", children: swatches.enumerated().map { index, color in
                UIAction(
                    title: "Color \(index + 1)",
                    image: UIImage(systemName: "circle.fill")?.withTintColor(UIColor(color), renderingMode: .alwaysOriginal)
                ) { [weak self] _ in self?.onAction?(.recolor(color)) }
            })))
        }
        bar.addArrangedSubview(menuButton("More for selection", "ellipsis", moreMenu(selection, engine, single)))
        bar.addArrangedSubview(button("Delete object", "trash", .delete))
    }

    private func moreMenu(_ selection: PageSelection, _ engine: SelectionEngine, _ single: CanvasObject?) -> UIMenu {
        func action(_ title: String, _ image: String?, _ action: Action) -> UIAction {
            UIAction(title: title, image: image.flatMap { UIImage(systemName: $0) }) { [weak self] _ in self?.onAction?(action) }
        }
        var items: [UIMenuElement] = []
        if let single, ObjectGroup(single) != nil {
            items.append(action("Ungroup", "rectangle.3.group.bubble", .ungroup))
        } else if single == nil {
            items.append(action("Group", "rectangle.3.group", .group))
        }
        let targets = engine.page.layers.reversed().filter { $0.isVisible && !$0.isLocked }
        if targets.count > 1 {
            items.append(UIMenu(title: "Move to layer", image: UIImage(systemName: "square.3.layers.3d"), children: targets.map {
                action($0.name, nil, .toLayer($0.id))
            }))
        }
        // Ink counts as one item, see `SelectionEngine.arrange`.
        let count = selection.objects.count + (selection.hasInk ? 1 : 0)
        if count > 1 {
            items.append(UIMenu(title: "Align", image: UIImage(systemName: "align.horizontal.left"), children: [
                action("Left", "align.horizontal.left", .align(.left)), action("Center", "align.horizontal.center", .align(.centre)),
                action("Right", "align.horizontal.right", .align(.right)), action("Top", "align.vertical.top", .align(.top)),
                action("Middle", "align.vertical.center", .align(.middle)), action("Bottom", "align.vertical.bottom", .align(.bottom)),
            ]))
        }
        if count > 2 {
            items.append(UIMenu(title: "Distribute", image: UIImage(systemName: "distribute.horizontal"), children: [
                action("Horizontally", "distribute.horizontal", .distribute(horizontally: true)),
                action("Vertically", "distribute.vertical", .distribute(horizontally: false)),
            ]))
        }
        return UIMenu(children: items.isEmpty ? [UIAction(title: "Nothing to arrange", attributes: .disabled) { _ in }] : items)
    }

    private func button(_ title: String, _ image: String, _ action: Action) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.onAction?(action) })
        if case .delete = action { style(button, title, image, UIColor(HexColor(rgb: 0xF06470))) } else { style(button, title, image, .white) }
        return button
    }

    private func menuButton(_ title: String, _ image: String, _ menu: UIMenu) -> UIButton {
        let button = UIButton(type: .system)
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        style(button, title, image, .white)
        return button
    }

    private func style(_ button: UIButton, _ title: String, _ image: String, _ color: UIColor) {
        button.setImage(UIImage(systemName: image), for: .normal)
        button.tintColor = color
        button.accessibilityLabel = title
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 40).isActive = true
    }

    // MARK: Layout

    private func place() {
        frameView.isHidden = handleObject == nil
        bar.isHidden = handleObject == nil
        guard let object = handleObject else { return }
        place(object)
        ghost.isHidden = true
        let padding = framePadding(of: object)
        let box = object.boundingBox.applying(CGAffineTransform(scaleX: scale, y: scale)).insetBy(dx: -padding.x, dy: -padding.y)
        let size = bar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let y = box.minY > size.height + 16 ? box.minY - size.height - 14 : min(box.maxY + 14, bounds.height - size.height)
        let x = min(max(box.midX - size.width / 2, 4), max(bounds.width - size.width - 4, 4))
        bar.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let count = (selection?.objects.count ?? 0) + (selection?.strokes.values.reduce(0) { $0 + $1.count } ?? 0)
        frameView.accessibilityLabel = count == 1 ? "1 item selected" : "\(count) items selected"
    }

    /// Around a straight line the frame gets some space, or its handles would lie on top of each other.
    private func framePadding(of object: CanvasObject) -> CGPoint {
        CGPoint(x: max(32 - object.width * scale, 0) / 2, y: max(32 - object.height * scale, 0) / 2)
    }

    private func place(_ object: CanvasObject) {
        frameView.transform = .identity
        let padding = framePadding(of: object)
        frameView.bounds.size = CGSize(width: object.width * scale + padding.x * 2, height: object.height * scale + padding.y * 2)
        frameView.center = CGPoint(x: (object.x + object.width / 2) * scale, y: (object.y + object.height / 2) * scale)
        frameView.transform = CGAffineTransform(rotationAngle: object.rotation * .pi / 180)
    }

    // MARK: Gestures

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        onSelect?(engine?.select(at: CGPoint(x: point.x / scale, y: point.y / scale), tolerance: 12 / scale, filter))
    }

    @objc private func looped(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            onSelect?(nil)
            let offset = gesture.translation(in: self)
            loopPoints = [CGPoint(x: point.x - offset.x, y: point.y - offset.y), point]
        case .changed:
            // Fewer points select the same and are tested faster.
            if let last = loopPoints.last, hypot(last.x - point.x, last.y - point.y) > 4 { loopPoints.append(point) }
        case .ended:
            let polygon = loopPoints.map { CGPoint(x: $0.x / scale, y: $0.y / scale) }
            loopPoints = []
            if let found = engine?.select(inside: polygon, filter), !found.isEmpty { onSelect?(found) }
        default:
            loopPoints = []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = UIBezierPath()
        for (index, point) in loopPoints.enumerated() { index == 0 ? path.move(to: point) : path.addLine(to: point) }
        loop.path = loopPoints.isEmpty ? nil : path.cgPath
        CATransaction.commit()
    }

    @objc private func moved(_ gesture: UIPanGestureRecognizer) {
        guard let page = engine?.page else { return }
        drag(gesture) { object, offset in object.moved(dx: offset.x, dy: offset.y, on: page.size) }
    }

    @objc private func resized(_ gesture: CornerPan) {
        drag(gesture) { object, offset in object.resized(dragging: gesture.corner, dx: offset.x, dy: offset.y) }
    }

    private func drag(_ gesture: UIPanGestureRecognizer, _ change: (CanvasObject, CGPoint) -> CanvasObject) {
        guard let object = handleObject else { return }
        let offset = gesture.translation(in: self)
        let changed = change(object, CGPoint(x: offset.x / scale, y: offset.y / scale))
        switch gesture.state {
        case .began:
            ghost.image = ghostImage(of: object)
            let padding = framePadding(of: object)
            ghost.frame = frameView.bounds.insetBy(dx: padding.x, dy: padding.y)
            ghost.isHidden = false
            bar.isHidden = true
            place(changed)
        case .changed:
            place(changed)
        case .ended:
            if changed == object {
                place()
            } else if selection?.singleObject != nil {
                onChange?(changed)
            } else {
                onTransform?(object.boundingBox, changed.boundingBox)
            }
        case .cancelled, .failed:
            place()
        default: break
        }
    }

    private func ghostImage(of object: CanvasObject) -> UIImage? {
        guard let selection, let engine, let content else { return nil }
        let pixels = scale * Double(traitCollection.displayScale)
        if selection.singleObject != nil { return PageRenderer.image(of: object, content: content, scale: pixels) }
        return PageRenderer.image(
            of: engine.objects(in: selection), ink: engine.ink(in: selection), area: object.boundingBox, content: content, scale: pixels)
    }

    private final class CornerPan: UIPanGestureRecognizer {
        var corner = CanvasObject.Corner.bottomRight
    }

    /// Accepts touches on the handles, which stick out of the frame.
    private final class SelectionFrame: UIView {
        let handles = CanvasObject.Corner.allCases.map { ($0, UIView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))) }

        override init(frame: CGRect) {
            super.init(frame: frame)
            for (_, handle) in handles {
                let dot = UIView(frame: CGRect(x: 15, y: 15, width: 14, height: 14))
                dot.backgroundColor = .white
                dot.layer.cornerRadius = 7
                dot.layer.borderWidth = 2
                dot.layer.borderColor = UIColor(HexColor(rgb: 0x8B75FF)).cgColor
                dot.isUserInteractionEnabled = false
                handle.addSubview(dot)
                addSubview(handle)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            for (corner, handle) in handles {
                handle.center = CGPoint(
                    x: corner == .topLeft || corner == .bottomLeft ? 0 : bounds.width,
                    y: corner == .topLeft || corner == .topRight ? 0 : bounds.height)
                bringSubviewToFront(handle)
            }
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            bounds.insetBy(dx: -22, dy: -22).contains(point)
        }
    }
}

/// Dragging a selection, a loop or an area must not scroll the notebook.
extension SelectionView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other.view is UIScrollView
    }
}

/// Covers a PDF page while an area is chosen. One finger or the Pencil draws the frame, two fingers
/// scroll.
final class RegionSelectionView: UIView, UIGestureRecognizerDelegate {
    /// Reports the chosen area in page coordinates.
    var onSelect: ((CGRect) -> Void)?
    var scale = 1.0
    private var start = CGPoint.zero
    private let shade = CAShapeLayer()
    private let outline = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        accessibilityIdentifier = "region-selection"
        shade.fillRule = .evenOdd
        shade.fillColor = UIColor.black.withAlphaComponent(0.35).cgColor
        outline.fillColor = nil
        outline.strokeColor = UIColor(HexColor(rgb: 0x8B75FF)).cgColor
        outline.lineWidth = 2
        layer.addSublayer(shade)
        layer.addSublayer(outline)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func clear() {
        shade.path = nil
        outline.path = nil
    }

    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        if gesture.state == .began {
            // The recognizer needs a few points of movement; the frame starts where the finger did.
            let offset = gesture.translation(in: self)
            start = CGPoint(x: point.x - offset.x, y: point.y - offset.y)
        }
        let rect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x), height: abs(point.y - start.y))
            .intersection(bounds)
        switch gesture.state {
        case .began, .changed:
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let path = UIBezierPath(rect: bounds)
            path.append(UIBezierPath(rect: rect))
            shade.path = path.cgPath
            outline.path = UIBezierPath(rect: rect).cgPath
            CATransaction.commit()
        case .ended:
            clear()
            let area = rect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            if !area.isNull, area.width > 15, area.height > 10 { onSelect?(area) }
        default:
            clear()
        }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other.view is UIScrollView
    }
}

/// Notices a touch without taking part in recognizing it.
final class TouchDownRecognizer: UIGestureRecognizer {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        action()
        state = .failed
    }
}
