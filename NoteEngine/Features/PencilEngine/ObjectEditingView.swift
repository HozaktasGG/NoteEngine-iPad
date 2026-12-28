import NoteEngineCore
import UIKit

enum CanvasMode { case ink, objects, region }

/// Covers a page while the object tool is active: tap to select, drag to move, corners to resize.
/// The document changes once, when the finger lifts, so that a drag is one undo step.
final class ObjectEditingView: UIView {
    enum Action { case duplicate, delete, openSource }

    var onSelect: ((UUID?) -> Void)?
    var onChange: ((CanvasObject) -> Void)?
    var onAction: ((Action, CanvasObject) -> Void)?

    private var page: Page?
    private var content: PageBackgroundContent?
    private var scale = 1.0
    private var object: CanvasObject?
    private let selection = SelectionFrame(frame: .zero)
    private let ghost = UIImageView(frame: .zero)
    private let bar = UIStackView()
    private var sourceButton: UIButton!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        selection.layer.borderWidth = 2
        selection.layer.borderColor = UIColor(HexColor(rgb: 0x8B75FF)).cgColor
        selection.isAccessibilityElement = true
        selection.accessibilityIdentifier = "selected-object"
        selection.accessibilityLabel = "Selected object"
        ghost.alpha = 0.75
        ghost.isHidden = true
        ghost.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        selection.addSubview(ghost)
        addSubview(selection)

        bar.backgroundColor = UIColor(HexColor(rgb: 0x222532))
        bar.layer.cornerRadius = 10
        bar.isLayoutMarginsRelativeArrangement = true
        bar.layoutMargins = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        sourceButton = button("Go to source", "arrow.uturn.backward.square", .openSource)
        for view in [sourceButton!, button("Duplicate object", "plus.square.on.square", .duplicate), button("Delete object", "trash", .delete)] {
            bar.addArrangedSubview(view)
        }
        addSubview(bar)

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        selection.addGestureRecognizer(pan(#selector(moved)))
        for (corner, handle) in selection.handles {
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

    private func button(_ title: String, _ image: String, _ action: Action) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
            guard let self, let object else { return }
            onAction?(action, object)
        })
        button.setImage(UIImage(systemName: image), for: .normal)
        button.tintColor = action == .delete ? UIColor(HexColor(rgb: 0xF06470)) : .white
        button.accessibilityLabel = title
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        return button
    }

    func configure(page: Page, content: PageBackgroundContent, scale: Double, selectedID: UUID?) {
        self.page = page
        self.content = content
        self.scale = scale
        // After an undo the object may be gone, and its layer may have been locked meanwhile.
        object = selectedID.flatMap { id in
            page.layers.contains { $0.isVisible && !$0.isLocked && $0.objects.contains { $0.id == id } } ? page.object(id) : nil
        }
        let clip = object.flatMap(PDFClip.init)
        sourceButton.isHidden = clip == nil
        sourceButton.accessibilityValue = clip.map { "\($0.sourceTitle), page \($0.sourcePageNumber)" }
        place()
    }

    private func place() {
        selection.isHidden = object == nil
        bar.isHidden = object == nil
        guard let object else { return }
        place(object)
        ghost.isHidden = true
        let size = bar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let reach = object.rotation.truncatingRemainder(dividingBy: 180) == 0 ? object.height : object.width
        let top = (object.y + object.height / 2 - reach / 2) * scale
        let bottom = (object.y + object.height / 2 + reach / 2) * scale
        let y = top > size.height + 16 ? top - size.height - 14 : min(bottom + 14, bounds.height - size.height)
        let x = min(max((object.x + object.width / 2) * scale - size.width / 2, 4), max(bounds.width - size.width - 4, 4))
        bar.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private func place(_ object: CanvasObject) {
        selection.transform = .identity
        selection.bounds.size = CGSize(width: object.width * scale, height: object.height * scale)
        selection.center = CGPoint(x: (object.x + object.width / 2) * scale, y: (object.y + object.height / 2) * scale)
        selection.transform = CGAffineTransform(rotationAngle: object.rotation * .pi / 180)
    }

    // MARK: Gestures

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        onSelect?(page?.object(atX: point.x / scale, y: point.y / scale)?.id)
    }

    @objc private func moved(_ gesture: UIPanGestureRecognizer) {
        guard let page else { return }
        drag(gesture) { object, offset in object.moved(dx: offset.x, dy: offset.y, on: page.size) }
    }

    @objc private func resized(_ gesture: CornerPan) {
        drag(gesture) { object, offset in object.resized(dragging: gesture.corner, dx: offset.x, dy: offset.y) }
    }

    private func drag(_ gesture: UIPanGestureRecognizer, _ change: (CanvasObject, CGPoint) -> CanvasObject) {
        guard let object, let content else { return }
        let offset = gesture.translation(in: self)
        let changed = change(object, CGPoint(x: offset.x / scale, y: offset.y / scale))
        switch gesture.state {
        case .began:
            ghost.image = PageRenderer.image(of: object, content: content, scale: scale * Double(traitCollection.displayScale))
            ghost.frame = selection.bounds
            ghost.isHidden = false
            bar.isHidden = true
            place(changed)
        case .changed:
            place(changed)
        case .ended:
            if changed == object { place() } else { onChange?(changed) }
        case .cancelled, .failed:
            place()
        default: break
        }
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

/// Dragging an object or an area must not scroll the notebook.
extension ObjectEditingView: UIGestureRecognizerDelegate {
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
