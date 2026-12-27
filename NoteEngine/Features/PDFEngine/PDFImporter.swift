import Foundation
import NoteEngineCore
import PDFKit

enum PDFImporter {
    /// Copies a PDF into the workspace as a new notebook. `url` may be outside the sandbox.
    static func importPDF(
        at url: URL, folderID: UUID?, defaultPaper: Paper, into store: WorkspaceStore
    ) async throws -> NotebookManifest {
        try await url.withSecurityScope {
            let sizes = await Task.detached { PDFSource(url: url)?.pageSizes }.value
            guard let sizes else { throw NoteEngineError.invalidPDF }
            return try await store.importPDF(
                from: url, title: url.deletingPathExtension().lastPathComponent, folderID: folderID,
                pageSizes: sizes, defaultPaper: defaultPaper)
        }
    }

    /// Text of every page, for search. Scanned pages yield empty strings.
    static func extractText(from url: URL) async -> [String] {
        // Extracting the text of a long PDF takes a while. What the user is waiting to see goes first.
        await PDFSourceCache.shared.source(for: url)?.annotationsReady()
        return await Task.detached(priority: .background) {
            Trace.log("text start")
            defer { Trace.log("text done") }
            guard let document = PDFDocument(url: url) else { return [""] }
            return (0..<document.pageCount).map { index in
                autoreleasepool { document.page(at: index)?.string ?? "" }
            }
        }.value
    }
}
