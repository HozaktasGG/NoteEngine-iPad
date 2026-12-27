import Foundation
import NoteEngineCore
import Observation
import PencilKit

/// Implemented by the canvas on screen; lets toolbar and page strip steer it.
@MainActor
protocol CanvasControlling: AnyObject {
    func inkDidChange(in layerID: UUID)
    func structureDidChange()
    func scroll(toPage index: Int, animated: Bool)
    func zoom(by factor: Double)
    func zoomToFitWidth()
    func zoomToFitPage()
}

/// One open notebook: the live document, its ink, undo history and autosave. Outlives the canvas
/// view, so switching tabs keeps position, zoom and undo.
@MainActor
@Observable
final class NotebookSession: Identifiable {
    let id: UUID
    private(set) var manifest: NotebookManifest
    private(set) var document: NotebookDocument
    private(set) var saveState: SaveState = .saved
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// Layers whose ink file is damaged. They are read-only so the original is never overwritten.
    private(set) var damagedLayers: Set<UUID> = []
    /// Changes whenever a page looks different; used as thumbnail key.
    private(set) var pageRevisions: [UUID: Int] = [:]
    /// Shown once as an alert.
    var notice: String?
    var currentPageIndex = 0
    /// Zoom, 1 = 100 %.
    var scale = 1.0

    @ObservationIgnored weak var canvas: (any CanvasControlling)?
    /// Scroll position, restored when the canvas is created again.
    @ObservationIgnored var viewport: (anchor: PageLayout.Anchor, scale: Double, fitsWidth: Bool)?
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored var onSaved: ((NotebookManifest) -> Void)?

    @ObservationIgnored private let store: WorkspaceStore
    @ObservationIgnored private var drawings: [UUID: PKDrawing] = [:]
    @ObservationIgnored private var unsavedInk: Set<UUID> = []
    @ObservationIgnored private var inkBeingSaved: Set<UUID> = []
    /// Layers the undo history refers to. They stay in memory: undo and redo are synchronous and
    /// must see the current drawing, not an empty stand-in for one that was released.
    @ObservationIgnored private var inkInUndoHistory: Set<UUID> = []
    @ObservationIgnored private var hasUnsavedStructure = false
    @ObservationIgnored private var autosaver: Autosaver!
    /// Distinguishes thumbnails of this session from those of an earlier one.
    @ObservationIgnored private let token = UUID().uuidString

    init(opened: OpenedNotebook, store: WorkspaceStore) {
        id = opened.manifest.id
        manifest = opened.manifest
        document = opened.document
        self.store = store
        undoManager.levelsOfUndo = 100
        undoManager.groupsByEvent = false // One change is one step, however quickly the next one follows.
        autosaver = Autosaver { [weak self] in try await self?.performSave() }
        autosaver.onStateChange = { [weak self] state in self?.saveState = state }
    }

    var currentPage: Page { document.pages[min(max(currentPageIndex, 0), document.pages.count - 1)] }

    func backgroundContent(of page: Page) -> PageBackgroundContent {
        PageBackgroundContent(page: page) { [document, id, store] assetID in
            document.assets.first { $0.id == assetID }.map { store.assetURL(notebook: id, asset: $0) }
        }
    }

    /// The library changed the title, folder or favourite flag.
    func adopt(_ manifest: NotebookManifest) { self.manifest = manifest }

    // MARK: Ink

    func cachedDrawing(for layerID: UUID) -> PKDrawing? { drawings[layerID] }

    /// Returns the live drawing of a layer, reading it from disk the first time. Nil when damaged.
    func drawing(for layerID: UUID) async -> PKDrawing? {
        if let drawing = drawings[layerID] { return drawing }
        if damagedLayers.contains(layerID) { return nil }
        do {
            let data = try await store.readInk(notebook: id, layer: layerID)
            let loaded = try data.map { try PKDrawing(data: $0) } ?? PKDrawing()
            // The user may have edited (undo) or another caller loaded it while this one was waiting.
            if let current = drawings[layerID] { return current }
            drawings[layerID] = loaded
            return loaded
        } catch {
            Log.storage.error("Ink could not be read: \(error.localizedDescription, privacy: .public)")
            damagedLayers.insert(layerID)
            return nil
        }
    }

    /// Called by the canvas after each completed stroke, erasure or lasso edit.
    func commit(_ drawing: PKDrawing, for layerID: UUID, replacing old: PKDrawing) {
        registerUndo(Change(document: nil, ink: [layerID: old]))
        storeInk(drawing, for: layerID)
        didChange()
    }

    private func storeInk(_ drawing: PKDrawing, for layerID: UUID) {
        guard !damagedLayers.contains(layerID) else { return }
        drawings[layerID] = drawing
        unsavedInk.insert(layerID)
        if let page = document.page(containingLayer: layerID) { pageRevisions[page.id, default: 0] += 1 }
    }

    /// Frees ink of pages that are far from the viewport and already on disk.
    func releaseInk(exceptPages pageIDs: Set<UUID>) {
        guard drawings.count > 24 else { return }
        let keep = Set(document.pages.filter { pageIDs.contains($0.id) }.flatMap { $0.layers.map(\.id) })
            .union(unsavedInk).union(inkBeingSaved).union(inkInUndoHistory)
        drawings = drawings.filter { keep.contains($0.key) }
    }

    /// Visible ink of a page for thumbnails.
    func visibleInk(of page: Page) async -> [UUID: PKDrawing] {
        var result: [UUID: PKDrawing] = [:]
        for layer in page.layers where layer.isVisible {
            result[layer.id] = await drawing(for: layer.id)
        }
        return result
    }

    func thumbnailKey(for page: Page) -> String {
        "\(token)-\(page.id.uuidString)-\(pageRevisions[page.id] ?? 0)"
    }

    // MARK: Pages

    func addPage(after index: Int) {
        edit { document in
            // Next to a PDF page the new page has the same size, so that they line up.
            let size = document.pages.indices.contains(index) ? document.pages[index].size : nil
            document.insertBlankPage(at: index + 1, size: size)
        }
        canvas?.scroll(toPage: min(index + 1, document.pages.count - 1), animated: true)
    }

    func deletePages(_ ids: Set<UUID>) { edit { $0.deletePages(ids) } }

    func movePage(_ id: UUID, to index: Int) { edit { $0.movePage(id, to: index) } }

    func duplicatePage(_ id: UUID) async {
        guard let page = document.pages.first(where: { $0.id == id }) else { return }
        guard let ink = await allInk(of: page) else { return }
        var changed = document
        guard let layers = changed.duplicatePage(id)?.layers else { return }
        let copies = Dictionary(uniqueKeysWithValues: layers.compactMap { pair in
            ink[pair.source].map { (pair.copy, $0) }
        })
        apply(Change(document: changed, ink: copies))
    }

    func rotatePage(_ id: UUID) async {
        guard let page = document.pages.first(where: { $0.id == id }) else { return }
        guard let ink = await allInk(of: page) else { return }
        let rotation = PageRotation.clockwise(pageSize: page.size)
        let transform = CGAffineTransform(
            a: rotation.a, b: rotation.b, c: rotation.c, d: rotation.d, tx: rotation.tx, ty: rotation.ty)
        var changed = document
        changed.rotatePageClockwise(id)
        apply(Change(document: changed, ink: ink.mapValues { $0.transformed(using: transform) }))
    }

    /// Changes the paper of one page, or of every paper page and of pages added later.
    func setPaper(_ paper: Paper, forAllPages: Bool) {
        let current = currentPage.id
        edit { document in
            if forAllPages { document.defaultPaper = paper }
            for index in document.pages.indices where forAllPages || document.pages[index].id == current {
                if case .paper = document.pages[index].background { document.pages[index].background = .paper(paper) }
            }
        }
    }

    /// Nil, with a notice to the user, when part of the ink is damaged: working on an incomplete
    /// page would make the loss permanent.
    private func allInk(of page: Page) async -> [UUID: PKDrawing]? {
        var result: [UUID: PKDrawing] = [:]
        for layer in page.layers {
            guard let drawing = await drawing(for: layer.id) else {
                notice = NoteEngineError.damagedDrawing.localizedDescription
                return nil
            }
            result[layer.id] = drawing
        }
        return result
    }

    private func edit(_ change: (inout NotebookDocument) -> Void) {
        var changed = document
        change(&changed)
        guard changed != document else { return }
        apply(Change(document: changed, ink: [:]))
    }

    // MARK: Undo

    /// The unit of undo: a new page structure, new ink for some layers, or both.
    private struct Change {
        var document: NotebookDocument?
        var ink: [UUID: PKDrawing]
    }

    /// Applies a change and registers its inverse. Undo and redo run through here as well.
    private func apply(_ change: Change) {
        let previousInk = Dictionary(uniqueKeysWithValues: change.ink.keys.map { ($0, drawings[$0] ?? PKDrawing()) })
        registerUndo(Change(document: change.document.map { _ in document }, ink: previousInk))
        if let document = change.document {
            for page in document.pages where self.document.pages.first(where: { $0.id == page.id }) != page {
                pageRevisions[page.id, default: 0] += 1
            }
            self.document = document
            hasUnsavedStructure = true
            currentPageIndex = min(currentPageIndex, document.pages.count - 1)
        }
        for (layerID, drawing) in change.ink { storeInk(drawing, for: layerID) }
        if change.document != nil { canvas?.structureDidChange() }
        for layerID in change.ink.keys { canvas?.inkDidChange(in: layerID) }
        didChange()
    }

    private func registerUndo(_ inverse: Change) {
        // While undoing or redoing, the manager opens the group for the opposite direction itself.
        let needsGroup = !undoManager.isUndoing && !undoManager.isRedoing
        if needsGroup { undoManager.beginUndoGrouping() }
        defer { if needsGroup { undoManager.endUndoGrouping() } }
        undoManager.registerUndo(withTarget: self) { session in
            // UndoManager calls back on the thread that called undo(), which is always the main thread.
            MainActor.assumeIsolated { session.apply(inverse) }
        }
        inkInUndoHistory.formUnion(inverse.ink.keys)
    }

    func undo() {
        guard undoManager.canUndo else { return }
        undoManager.undo()
        updateUndoState()
    }

    func redo() {
        guard undoManager.canRedo else { return }
        undoManager.redo()
        updateUndoState()
    }

    private func updateUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    // MARK: Saving

    private func didChange() {
        autosaver.markChanged()
        // During an undo the manager still reports the old state, so read it afterwards. This also
        // covers the system's three-finger gestures, which bypass `undo()` below.
        Task { updateUndoState() }
    }

    /// Writes pending changes and returns when they are on disk or saving has failed.
    func flush() async { await autosaver.flush() }

    var hasUnsavedChanges: Bool { autosaver.hasUnsavedChanges }

    private func performSave() async throws {
        let layerIDs = unsavedInk
        let ink = drawings.filter { layerIDs.contains($0.key) }
        let structure = hasUnsavedStructure ? document : nil
        unsavedInk = []
        hasUnsavedStructure = false
        inkBeingSaved = layerIDs
        defer { inkBeingSaved = [] }
        do {
            let data = await Task.detached(priority: .userInitiated) { ink.mapValues { $0.dataRepresentation() } }.value
            let saved = try await store.save(notebook: id, document: structure, ink: data)
            manifest = saved
            onSaved?(saved)
        } catch {
            // Put everything back; the autosaver retries.
            unsavedInk.formUnion(layerIDs)
            hasUnsavedStructure = hasUnsavedStructure || structure != nil
            Log.storage.error("Saving failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }
}
