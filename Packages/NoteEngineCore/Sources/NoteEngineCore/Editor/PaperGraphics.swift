#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Resolution-independent drawing instructions for a paper template, shared by the screen, the
/// thumbnails and PDF export so that they always agree.
public struct PaperGraphics: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public var x1, y1, x2, y2: Double
    }

    /// Lines drawn with the same width and colour.
    public struct LineGroup: Equatable, Sendable {
        public var lines: [Line]
        public var width: Double
        public var color: HexColor
    }

    public var lineGroups: [LineGroup] = []
    public var dots: [CGPoint] = []
    public var dotRadius: Double = 0
    public var dotColor: HexColor

    /// - Parameter clip: only rules touching this rectangle are produced (one tile of the page).
    public init(paper: Paper, size: PageSize, clip: CGRect) {
        dotColor = paper.ruleColor
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let area = clip.intersection(bounds)
        guard !area.isNull, !area.isEmpty else { return }
        let spacing = max(paper.spacing, 3)
        let width = paper.lineWidth
        let color = paper.ruleColor
        let strong = color.withOpacity(min(Double(color.alpha) / 255 * 1.7, 1))

        func add(_ lines: [Line], width: Double, color: HexColor) {
            if !lines.isEmpty { lineGroups.append(LineGroup(lines: lines, width: width, color: color)) }
        }
        func horizontals(_ step: Double, from start: Double = 0, to end: Double = .infinity) -> [Line] {
            Self.multiples(of: step, in: Double(area.minY) - 1...Double(area.maxY) + 1, offset: start)
                .filter { $0 > start - 0.001 && $0 < min(end, size.height) }
                .map { Line(x1: Double(area.minX), y1: $0, x2: Double(area.maxX), y2: $0) }
        }
        func verticals(_ step: Double) -> [Line] {
            Self.multiples(of: step, in: Double(area.minX) - 1...Double(area.maxX) + 1)
                .filter { $0 > 0 && $0 < size.width }
                .map { Line(x1: $0, y1: Double(area.minY), x2: $0, y2: Double(area.maxY)) }
        }

        switch paper.template {
        case .blank:
            break
        case .lined:
            add(horizontals(spacing, from: spacing * 3), width: width, color: strong)
            add([Line(x1: 64, y1: Double(area.minY), x2: 64, y2: Double(area.maxY))],
                width: width, color: HexColor(rgb: 0xF06470).withOpacity(0.4))
        case .squared:
            add(horizontals(spacing).filter { $0.y1 > 0 } + verticals(spacing), width: width, color: color)
        case .engineering:
            add(horizontals(spacing).filter { $0.y1 > 0 } + verticals(spacing), width: width * 0.6, color: color)
            add(horizontals(spacing * 5).filter { $0.y1 > 0 } + verticals(spacing * 5), width: width * 1.4, color: strong)
        case .dotted:
            dotRadius = max(width, 0.6)
            dotColor = strong
            let xs = Self.multiples(of: spacing, in: Double(area.minX) - 1...Double(area.maxX) + 1).filter { $0 > 0 && $0 < size.width }
            let ys = Self.multiples(of: spacing, in: Double(area.minY) - 1...Double(area.maxY) + 1).filter { $0 > 0 && $0 < size.height }
            dots = ys.flatMap { y in xs.map { x in CGPoint(x: x, y: y) } }
        case .isometric:
            let slope = 1 / 3.0.squareRoot() // tan 30°
            var lines = verticals(spacing * 3.0.squareRoot() / 2)
            for direction in [slope, -slope] {
                // y = direction·x + k·spacing; keep the k whose line crosses the area.
                let shifts = [direction * Double(area.minX), direction * Double(area.maxX)]
                let range = (Double(area.minY) - shifts.max()!)...(Double(area.maxY) - shifts.min()!)
                lines += Self.multiples(of: spacing, in: range).map { intercept in
                    Line(x1: Double(area.minX), y1: direction * Double(area.minX) + intercept,
                         x2: Double(area.maxX), y2: direction * Double(area.maxX) + intercept)
                }
            }
            add(lines, width: width, color: color)
        case .cornell:
            let header = size.height * 0.1, summary = size.height * 0.82, cue = size.width * 0.3
            add(horizontals(spacing, from: header + spacing, to: summary - 1), width: width, color: color)
            add([Line(x1: 0, y1: header, x2: size.width, y2: header),
                 Line(x1: 0, y1: summary, x2: size.width, y2: summary),
                 Line(x1: cue, y1: header, x2: cue, y2: summary)], width: width * 2, color: strong)
        }
    }

    private static func multiples(of step: Double, in range: ClosedRange<Double>, offset: Double = 0) -> [Double] {
        let first = Int(((range.lowerBound - offset) / step).rounded(.up))
        let last = Int(((range.upperBound - offset) / step).rounded(.down))
        return first <= last ? (first...last).map { offset + Double($0) * step } : []
    }
}
