import NoteEngineCore
import PencilKit
import UIKit

/// Renders page thumbnails and notebook covers off the main thread, a few at a time.
actor ThumbnailService {
    private let store: WorkspaceStore
    private let memory = NSCache<NSString, UIImage>()
    private let coverDirectory: URL
    private var running: [String: Task<UIImage?, Never>] = [:]

    init(store: WorkspaceStore) {
        self.store = store
        memory.countLimit = 300
        coverDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
    }

    /// First page of a notebook. Cached on disk and refreshed when the notebook changes.
    func cover(for notebook: NotebookManifest) async -> UIImage? {
        let stamp = Int(notebook.modifiedAt.timeIntervalSince1970 * 1000)
        let key = "\(notebook.id.uuidString)-\(stamp)"
        let file = coverDirectory.appendingPathComponent(key + ".jpg")
        return await cached(key) { [store, coverDirectory] in
            if let image = UIImage(contentsOfFile: file.path) { return image }
            Trace.log("cover start")
            guard let opened = try? await store.readNotebook(notebook.id), let page = opened.document.pages.first else { return nil }
            var drawings: [UUID: PKDrawing] = [:]
            for layer in page.layers where layer.isVisible {
                if let data = try? await store.readInk(notebook: notebook.id, layer: layer.id) {
                    drawings[layer.id] = try? PKDrawing(data: data)
                }
            }
            let content = PageBackgroundContent(page: page) { id in
                opened.document.assets.first { $0.id == id }.map { store.assetURL(notebook: notebook.id, asset: $0) }
            }
            await content.prepare()
            let image = PageRenderer.image(of: content, layers: page.layers, drawings: drawings, width: 220, scale: 2)
            // Remove covers of earlier versions before writing the current one.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: coverDirectory.path)) ?? []
            where name.hasPrefix(notebook.id.uuidString) {
                try? FileManager.default.removeItem(at: coverDirectory.appendingPathComponent(name))
            }
            Trace.log("cover drawn")
            try? image.jpegData(compressionQuality: 0.8)?.write(to: file)
            return image
        }
    }

    /// - Parameter key: must change whenever the page's appearance changes.
    func page(
        key: String, content: PageBackgroundContent, layers: [Layer], drawings: [UUID: PKDrawing], width: CGFloat
    ) async -> UIImage? {
        await cached("\(key)@\(Int(width))") {
            Trace.log("thumbnail start")
            await content.prepare()
            Trace.log("thumbnail prepared")
            defer { Trace.log("thumbnail drawn") }
            return PageRenderer.image(of: content, layers: layers, drawings: drawings, width: width, scale: 2)
        }
    }

    private func cached(_ key: String, render: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
        if let image = memory.object(forKey: key as NSString) { return image }
        if let task = running[key] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { await render() } // On screen, with a blank page until done
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image { memory.setObject(image, forKey: key as NSString) }
        return image
    }
}
