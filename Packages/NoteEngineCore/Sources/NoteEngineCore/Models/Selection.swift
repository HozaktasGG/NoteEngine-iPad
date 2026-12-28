#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// What the selection tool picks up. Everything else on the page stays untouched.
public struct SelectionFilter: Hashable, Sendable, Codable {
    public var includesInk = true
    public var includesObjects = true
    /// Only ink of this colour; nil for any.
    public var inkColor: HexColor?
    /// Off: the active layer only.
    public var includesAllLayers = false

    public init() {}
    public var isDefault: Bool { self == SelectionFilter() }
}

public enum SelectionGeometry {
    /// Even-odd rule, with the last point connected to the first.
    public static func polygon(_ polygon: [CGPoint], contains point: CGPoint) -> Bool {
        guard polygon.count > 2 else { return false }
        var isInside = false
        var previous = polygon[polygon.count - 1]
        for current in polygon {
            if (current.y > point.y) != (previous.y > point.y),
               point.x < (previous.x - current.x) * (point.y - current.y) / (previous.y - current.y) + current.x {
                isInside.toggle()
            }
            previous = current
        }
        return isInside
    }

    /// A loop drawn by hand rarely encloses everything it means. Half is enough.
    public static func isMostlyInside(_ points: [CGPoint], _ polygon: [CGPoint]) -> Bool {
        guard !points.isEmpty else { return false }
        return points.filter { self.polygon(polygon, contains: $0) }.count * 2 >= points.count
    }

    public enum Alignment: CaseIterable, Sendable { case left, centre, right, top, middle, bottom }

    /// How far to move each frame so that all of them line up at the edge of their common frame.
    public static func offsets(aligning frames: [CGRect], _ alignment: Alignment) -> [CGSize] {
        guard let first = frames.first else { return [] }
        let all = frames.dropFirst().reduce(first) { $0.union($1) }
        return frames.map { frame in
            switch alignment {
            case .left: CGSize(width: all.minX - frame.minX, height: 0)
            case .centre: CGSize(width: all.midX - frame.midX, height: 0)
            case .right: CGSize(width: all.maxX - frame.maxX, height: 0)
            case .top: CGSize(width: 0, height: all.minY - frame.minY)
            case .middle: CGSize(width: 0, height: all.midY - frame.midY)
            case .bottom: CGSize(width: 0, height: all.maxY - frame.maxY)
            }
        }
    }

    /// How far to move each frame so that the gaps between neighbours are equal. The outer two stay.
    public static func offsets(distributing frames: [CGRect], horizontally: Bool) -> [CGSize] {
        func start(_ frame: CGRect) -> CGFloat { horizontally ? frame.minX : frame.minY }
        func length(_ frame: CGRect) -> CGFloat { horizontally ? frame.width : frame.height }
        var result = [CGSize](repeating: CGSize(width: 0, height: 0), count: frames.count)
        guard frames.count > 2 else { return result }
        let order = frames.indices.sorted { start(frames[$0]) < start(frames[$1]) }
        let first = frames[order[0]], last = frames[order[order.count - 1]]
        let inner = order.dropFirst().dropLast()
        let space = start(last) - start(first) - length(first) - inner.reduce(0) { $0 + length(frames[$1]) }
        let gap = space / CGFloat(order.count - 1)
        var position = start(first) + length(first) + gap
        for index in inner {
            let offset = position - start(frames[index])
            result[index] = horizontally ? CGSize(width: offset, height: 0) : CGSize(width: 0, height: offset)
            position += length(frames[index]) + gap
        }
        return result
    }
}

extension CanvasObject {
    /// Corners on the page, rotation included.
    public var corners: [CGPoint] {
        let angle = rotation * .pi / 180
        return Corner.allCases.map { corner in
            let dx = corner.signs.x * width / 2, dy = corner.signs.y * height / 2
            return CGPoint(
                x: x + width / 2 + dx * cos(angle) - dy * sin(angle), y: y + height / 2 + dx * sin(angle) + dy * cos(angle))
        }
    }

    public var boundingBox: CGRect {
        let corners = corners
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Scales size and position about a fixed point.
    public func scaled(by factor: Double, about anchor: CGPoint) -> CanvasObject {
        var copy = self
        copy.width = width * factor
        copy.height = height * factor
        copy.x = Double(anchor.x) + (x - Double(anchor.x)) * factor
        copy.y = Double(anchor.y) + (y - Double(anchor.y)) * factor
        return copy
    }
}
