#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Geometry of a vertically scrolling notebook at a fixed scale. The editor asks it which pages
/// are visible and creates views for those only.
public struct PageLayout: Equatable, Sendable {
    public let scale: Double
    public let frames: [CGRect]
    public let contentSize: CGSize

    public init(pageSizes: [PageSize], scale: Double, viewportWidth: Double, spacing: Double = 24, margin: Double = 24) {
        self.scale = scale
        let widest = (pageSizes.map(\.width).max() ?? 0) * scale
        let contentWidth = max(viewportWidth, widest + 2 * margin)
        var y = margin
        var frames: [CGRect] = []
        frames.reserveCapacity(pageSizes.count)
        for size in pageSizes {
            let width = size.width * scale, height = size.height * scale
            frames.append(CGRect(x: (contentWidth - width) / 2, y: y, width: width, height: height))
            y += height + spacing
        }
        self.frames = frames
        self.contentSize = CGSize(width: contentWidth, height: frames.isEmpty ? 0 : y - spacing + margin)
    }

    /// Scale at which the widest page fills the viewport.
    public static func fitWidthScale(pageSizes: [PageSize], viewportWidth: Double, margin: Double = 24) -> Double {
        guard let widest = pageSizes.map(\.width).max(), widest > 0 else { return 1 }
        return max((viewportWidth - 2 * margin) / widest, 0.05)
    }

    /// Scale at which one page is visible in full.
    public static func fitPageScale(page: PageSize, viewport: CGSize, margin: Double = 24) -> Double {
        guard page.width > 0, page.height > 0 else { return 1 }
        return max(min(
            (Double(viewport.width) - 2 * margin) / page.width,
            (Double(viewport.height) - 2 * margin) / page.height), 0.05)
    }

    /// Pages that intersect the vertical span of `rect`, extended by `overscan` on both sides.
    public func pages(in rect: CGRect, overscan: Double = 0) -> Range<Int> {
        let top = Double(rect.minY) - overscan, bottom = Double(rect.maxY) + overscan
        let first = firstIndex { Double($0.maxY) > top }
        let last = firstIndex { Double($0.minY) >= bottom }
        return first..<max(first, last)
    }

    /// The page the reader is looking at: the one under `y`, or the closest one.
    public func page(at y: Double) -> Int {
        guard !frames.isEmpty else { return 0 }
        let index = min(firstIndex { Double($0.maxY) > y }, frames.count - 1)
        guard index > 0, Double(frames[index].minY) > y else { return index }
        return y - Double(frames[index - 1].maxY) < Double(frames[index].minY) - y ? index - 1 : index
    }

    /// Frames are sorted, so the first match of a monotonic predicate is found by bisection.
    private func firstIndex(where matches: (CGRect) -> Bool) -> Int {
        var low = 0, high = frames.count
        while low < high {
            let middle = (low + high) / 2
            if matches(frames[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    // MARK: Positions that survive a change of scale

    /// A point relative to a page, in unscaled page coordinates. It may lie outside the page.
    public struct Anchor: Equatable, Sendable {
        public var page: Int
        public var x: Double
        public var y: Double

        public init(page: Int, x: Double, y: Double) {
            self.page = page
            self.x = x
            self.y = y
        }
    }

    public func anchor(at point: CGPoint) -> Anchor {
        guard !frames.isEmpty else { return Anchor(page: 0, x: 0, y: 0) }
        let index = page(at: Double(point.y))
        let frame = frames[index]
        return Anchor(page: index, x: Double(point.x - frame.minX) / scale, y: Double(point.y - frame.minY) / scale)
    }

    public func point(for anchor: Anchor) -> CGPoint {
        guard !frames.isEmpty else { return .zero }
        let frame = frames[min(max(anchor.page, 0), frames.count - 1)]
        return CGPoint(x: Double(frame.minX) + anchor.x * scale, y: Double(frame.minY) + anchor.y * scale)
    }
}
