import Foundation

public enum PenKind: String, Hashable, Sendable, Codable, CaseIterable {
    case ballpoint, fountain, technical, pencil, highlighter

    public var displayName: String {
        switch self {
        case .ballpoint: "Ballpoint pen"
        case .fountain: "Fountain pen"
        case .technical: "Technical pen"
        case .pencil: "Pencil"
        case .highlighter: "Highlighter"
        }
    }

    public var widthRange: ClosedRange<Double> {
        switch self {
        case .ballpoint, .fountain, .technical: 0.5...12
        case .pencil: 1...16
        case .highlighter: 6...40
        }
    }

    public var defaultStyle: PenStyle {
        switch self {
        case .ballpoint: PenStyle(color: HexColor(rgb: 0x14151A), width: 2.2)
        case .fountain: PenStyle(color: HexColor(rgb: 0x1F3FBF), width: 3)
        case .technical: PenStyle(color: HexColor(rgb: 0x14151A), width: 1.4)
        case .pencil: PenStyle(color: HexColor(rgb: 0x3A3C46), width: 3)
        case .highlighter: PenStyle(color: HexColor(rgb: 0xFFD83D), width: 18, opacity: 0.45)
        }
    }
}

public struct PenStyle: Hashable, Sendable, Codable {
    public var color: HexColor
    public var width: Double
    public var opacity: Double

    public init(color: HexColor, width: Double, opacity: Double = 1) {
        self.color = color
        self.width = width
        self.opacity = opacity
    }
}

public enum EraserMode: String, Hashable, Sendable, Codable, CaseIterable {
    /// Removes the whole stroke that is touched.
    case object
    /// Removes only the touched part of a stroke.
    case partial
}

public enum EditorTool: Hashable, Sendable, Codable {
    case pen(PenKind)
    case eraser
    /// Selects ink.
    case lasso
    /// Selects, moves and resizes objects such as PDF clips.
    case objects
}

/// The toolbar state. Every pen remembers its own style.
public struct ToolSettings: Hashable, Sendable, Codable {
    public private(set) var selected: EditorTool = .pen(.ballpoint)
    /// Target of the Apple Pencil "switch to previous tool" action.
    public private(set) var previous: EditorTool = .eraser
    private var styles: [String: PenStyle] = [:]
    public var eraserMode: EraserMode = .object
    public var eraserWidth: Double = 16
    public var swatches: [HexColor] = ToolSettings.defaultSwatches

    public static let defaultSwatches = [
        HexColor(rgb: 0x14151A), HexColor(rgb: 0x2F6BFF), HexColor(rgb: 0xF0444F), HexColor(rgb: 0x1E9E5A),
        HexColor(rgb: 0xFFD83D),
    ]

    public init() {}

    public func style(for kind: PenKind) -> PenStyle { styles[kind.rawValue] ?? kind.defaultStyle }

    public mutating func setStyle(_ style: PenStyle, for kind: PenKind) {
        var style = style
        style.width = min(max(style.width, kind.widthRange.lowerBound), kind.widthRange.upperBound)
        style.opacity = min(max(style.opacity, 0.05), 1)
        styles[kind.rawValue] = style
    }

    public mutating func select(_ tool: EditorTool) {
        guard tool != selected else { return }
        previous = selected
        selected = tool
    }

    /// Eraser on, or back to the tool that was active before it.
    public mutating func toggleEraser() {
        select(selected == .eraser ? previous : .eraser)
    }

    public mutating func switchToPrevious() { select(previous) }
}
