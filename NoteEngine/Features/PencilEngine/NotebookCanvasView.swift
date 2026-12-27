import NoteEngineCore
import SwiftUI

struct NotebookCanvasView: UIViewControllerRepresentable {
    let session: NotebookSession
    @Binding var tools: ToolSettings
    let allowsFingerDrawing: Bool

    func makeUIViewController(context: Context) -> NotebookCanvasController {
        NotebookCanvasController(session: session, tools: tools, allowsFingerDrawing: allowsFingerDrawing)
    }

    func updateUIViewController(_ controller: NotebookCanvasController, context: Context) {
        let tools = $tools
        controller.onToolsChange = { tools.wrappedValue = $0 }
        controller.update(tools: self.tools, allowsFingerDrawing: allowsFingerDrawing)
    }
}
