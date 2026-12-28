import NoteEngineCore
import SwiftUI

struct NotebookCanvasView: UIViewControllerRepresentable {
    let session: NotebookSession
    @Binding var tools: ToolSettings
    let allowsFingerDrawing: Bool
    let filter: SelectionFilter
    let onTouch: () -> Void
    let onCopy: (SelectionClipboard) -> Void
    let onOpenSource: (PDFClip) -> Void

    func makeUIViewController(context: Context) -> NotebookCanvasController {
        NotebookCanvasController(session: session, tools: tools, allowsFingerDrawing: allowsFingerDrawing)
    }

    func updateUIViewController(_ controller: NotebookCanvasController, context: Context) {
        let tools = $tools
        controller.onToolsChange = { tools.wrappedValue = $0 }
        controller.onTouch = onTouch
        controller.onOpenSource = onOpenSource
        controller.onCopy = onCopy
        controller.update(
            tools: self.tools, allowsFingerDrawing: allowsFingerDrawing, isSelectingRegion: session.isSelectingRegion,
            filter: filter)
    }
}
