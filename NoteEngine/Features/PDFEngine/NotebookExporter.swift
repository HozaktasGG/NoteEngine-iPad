import CoreGraphics
import NoteEngineCore
import PencilKit
import UIKit

/// Creates files for sharing. Reads saved data only: flush the open session first.
struct NotebookExporter {
    let store: WorkspaceStore

    /// Ink is rasterized at this many pixels per point (216 dpi). Text, PDF content and paper rules
    /// stay vector graphics.
    private static let inkScale: CGFloat = 3

    /// A flattened PDF with paper or original pages, plus handwriting.
    /// - Parameter selected: only these pages; nil for all
    func annotatedPDF(of notebook: NotebookManifest, pages selected: Set<UUID>? = nil, progress: @Sendable (Double) -> Void) async throws -> URL {
        let opened = try await store.readNotebook(notebook.id)
        let url = try TemporaryFiles.url(named: notebook.title, extension: "pdf")
        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else {
            throw NoteEngineError.fileOperation("cannot create the PDF")
        }
        defer { context.closePDF() }
        let pages = opened.document.pages.filter { selected?.contains($0.id) ?? true }
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            let drawings = try await drawings(of: page, in: notebook.id)
            var content = content(of: page, in: opened)
            content.minimumInkScale = Self.inkScale
            await content.prepare()
            let area = PageRenderer.usedArea(of: content, layers: page.layers, drawings: drawings)
            autoreleasepool {
                var box = CGRect(origin: .zero, size: area.size)
                context.beginPage(mediaBox: &box)
                context.translateBy(x: 0, y: box.height)
                context.scaleBy(x: 1, y: -1)
                context.translateBy(x: -area.minX, y: -area.minY)
                PageRenderer.drawBackground(content, clip: area, in: context)
                PageRenderer.drawLayers(
                    page.layers, drawings: drawings, content: content, clip: area, scale: Self.inkScale, in: context)
                context.endPage()
            }
            progress(Double(index + 1) / Double(pages.count))
        }
        return url
    }

    func image(ofPage pageID: UUID, in notebook: NotebookManifest) async throws -> URL {
        let opened = try await store.readNotebook(notebook.id)
        guard let index = opened.document.pageIndex(of: pageID) else { throw NoteEngineError.notebookNotFound }
        let page = opened.document.pages[index]
        let content = content(of: page, in: opened)
        await content.prepare()
        let drawings = try await drawings(of: page, in: notebook.id)
        let area = PageRenderer.usedArea(of: content, layers: page.layers, drawings: drawings)
        let image = PageRenderer.image(
            of: content, layers: page.layers, drawings: drawings, width: area.width,
            scale: min(Self.inkScale, (40_000_000 / (area.width * area.height)).squareRoot())) // At most 40 megapixels
        guard let data = image.pngData() else { throw NoteEngineError.fileOperation("cannot create the image") }
        let url = try TemporaryFiles.url(named: "\(notebook.title) – page \(index + 1)", extension: "png")
        try data.write(to: url)
        return url
    }

    /// The untouched file the notebook was created from.
    func originalPDF(of notebook: NotebookManifest) async throws -> URL {
        let opened = try await store.readNotebook(notebook.id)
        guard let asset = opened.document.sourcePDF else {
            throw NoteEngineError.invalidPDF
        }
        let url = try TemporaryFiles.url(
            named: (asset.originalName as NSString).deletingPathExtension, extension: "pdf")
        try FileManager.default.copyItem(at: store.assetURL(notebook: notebook.id, asset: asset), to: url)
        return url
    }

    /// An editable copy for another device or for safekeeping.
    func notebookFile(of notebook: NotebookManifest) async throws -> URL {
        let url = try TemporaryFiles.url(named: notebook.title, extension: "noteengine")
        try await store.exportNotebook(notebook.id, to: url)
        return url
    }

    private func content(of page: Page, in opened: OpenedNotebook) -> PageBackgroundContent {
        PageBackgroundContent(page: page) { id in
            opened.document.assets.first { $0.id == id }
                .map { store.assetURL(notebook: opened.manifest.id, asset: $0) }
        }
    }

    /// Throws for damaged ink: an export must not silently omit handwriting.
    private func drawings(of page: Page, in notebookID: UUID) async throws -> [UUID: PKDrawing] {
        var result: [UUID: PKDrawing] = [:]
        for layer in page.layers where layer.isVisible {
            if let data = try await store.readInk(notebook: notebookID, layer: layer.id) {
                result[layer.id] = try PKDrawing(data: data)
            }
        }
        return result
    }
}
