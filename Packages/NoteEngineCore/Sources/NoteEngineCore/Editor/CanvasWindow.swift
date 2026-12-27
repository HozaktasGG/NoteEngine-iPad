#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Limits how large the live ink canvas of a page gets.
///
/// A canvas allocates drawing buffers for its whole bounds. At high zoom a page is far larger than
/// the screen, so instead of covering the page the canvas covers a window around the visible part.
/// The window has slack on every side and moves only when the viewport is about to leave it, which
/// keeps scrolling free of per-frame canvas relayouts.
public enum CanvasWindow {
    /// - Parameters:
    ///   - page: scaled page size
    ///   - visible: visible part of the page in the same coordinates
    ///   - current: the window in use, if any
    /// - Returns: the window to use, always inside the page. Equal to `current` when it still serves.
    public static func frame(page: CGSize, visible: CGRect, viewport: CGSize, current: CGRect?) -> CGRect {
        let bounds = CGRect(origin: .zero, size: page)
        let slackX = Double(viewport.width) / 2, slackY = Double(viewport.height) / 2
        // Small enough to be covered completely: never needs to move.
        if Double(page.width) <= Double(viewport.width) + 2 * slackX,
           Double(page.height) <= Double(viewport.height) + 2 * slackY {
            return bounds
        }
        let needed = visible.intersection(bounds)
        guard !needed.isNull, !needed.isEmpty else { return current.map { $0.intersection(bounds) } ?? .zero }
        if let current, bounds.covers(current), current.covers(needed) { return current }
        return needed.insetBy(dx: -slackX, dy: -slackY).intersection(bounds)
    }
}

extension CGRect {
    /// `contains(_:)` with half a point of tolerance. The Foundation version goes through a rounded
    /// `union`, so equal edges can compare as "outside" and would move the canvas for no reason.
    func covers(_ other: CGRect) -> Bool {
        other.minX >= minX - 0.5 && other.minY >= minY - 0.5 && other.maxX <= maxX + 0.5 && other.maxY <= maxY + 0.5
    }
}
