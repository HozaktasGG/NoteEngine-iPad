import Foundation

/// A writing tool as the toolbar shows it.
public enum ToolbarTool: String, Hashable, Sendable, Codable, CaseIterable {
    case ballpoint, fountain, technical, pencil, highlighter, eraser, lasso, objects

    public var tool: EditorTool {
        switch self {
        case .ballpoint: .pen(.ballpoint)
        case .fountain: .pen(.fountain)
        case .technical: .pen(.technical)
        case .pencil: .pen(.pencil)
        case .highlighter: .pen(.highlighter)
        case .eraser: .eraser
        case .lasso: .lasso
        case .objects: .objects
        }
    }

    public var displayName: String {
        switch self {
        case .eraser: "Eraser"
        case .lasso: "Lasso"
        case .objects: "Move objects"
        default: if case .pen(let kind) = tool { kind.displayName } else { rawValue.capitalized }
        }
    }
}

public enum ToolbarEdge: String, Hashable, Sendable, Codable, CaseIterable {
    case top, left, right
    public var displayName: String { rawValue.capitalized }
}

/// Which writing tools are shown, in which order and on which side of the page.
public struct ToolbarLayout: Hashable, Sendable, Codable {
    /// Every tool exactly once, hidden ones included, so that showing one again keeps its place.
    public private(set) var order: [ToolbarTool] = ToolbarTool.allCases
    public private(set) var hidden: Set<ToolbarTool> = []
    public var edge: ToolbarEdge = .top

    public init() {}

    public var visible: [ToolbarTool] { order.filter { !hidden.contains($0) } }

    /// The last visible tool cannot be hidden.
    public mutating func setHidden(_ isHidden: Bool, _ tool: ToolbarTool) {
        if !isHidden {
            hidden.remove(tool)
        } else if visible != [tool] {
            hidden.insert(tool)
        }
    }

    /// Moves a tool so that it ends up at `destination` in the resulting order.
    public mutating func move(_ tool: ToolbarTool, to destination: Int) {
        order.removeAll { $0 == tool }
        order.insert(tool, at: min(max(destination, 0), order.count))
    }

    private enum CodingKeys: String, CodingKey { case order, hidden, edge }

    /// Accepts files of other versions: unknown tools are dropped, tools missing in the file appended.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func tools(_ key: CodingKeys) throws -> [ToolbarTool] {
            try (container.decodeIfPresent([String].self, forKey: key) ?? []).compactMap(ToolbarTool.init)
        }
        var seen = Set<ToolbarTool>()
        order = try (tools(.order) + ToolbarTool.allCases).filter { seen.insert($0).inserted }
        hidden = Set(try tools(.hidden))
        if visible.isEmpty { hidden = [] }
        edge = try container.decodeIfPresent(String.self, forKey: .edge).flatMap(ToolbarEdge.init) ?? .top
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(order, forKey: .order)
        try container.encode(ToolbarTool.allCases.filter(hidden.contains), forKey: .hidden) // Stable order
        try container.encode(edge, forKey: .edge)
    }
}
