import NoteEngineCore
import PencilKit

/// Maps NoteEngine's tools to PencilKit. The rest of the app never mentions PencilKit tool types.
enum InkTools {
    static func tool(for settings: ToolSettings) -> any PKTool {
        switch settings.selected {
        case .pen(let kind):
            let style = settings.style(for: kind)
            return PKInkingTool(
                inkType(for: kind), color: UIColor(style.color.withOpacity(style.opacity)), width: style.width)
        case .eraser:
            switch settings.eraserMode {
            case .object: return PKEraserTool(.vector)
            case .partial: return PKEraserTool(.fixedWidthBitmap, width: settings.eraserWidth)
            }
        case .lasso, .objects: // Objects are handled above the canvas, which gets no touches then.
            return PKLassoTool()
        }
    }

    private static func inkType(for kind: PenKind) -> PKInkingTool.InkType {
        switch kind {
        case .ballpoint: .pen
        case .fountain: .fountainPen
        case .technical: .monoline
        case .pencil: .pencil
        case .highlighter: .marker
        }
    }
}
