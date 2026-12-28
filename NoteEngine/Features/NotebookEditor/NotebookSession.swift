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
    /// Scrolls to an area of a page, in page coordinates, and marks it for a moment.
    func reveal(_ areas: [CGRect], onPage index: Int)
    func select(_ selection: PageSelection?)
    /// Middle of the visible area, in coordinates of the page there.
    var visibleCenter: (page: Int, point: CGPoint) { get }
}

/// Copied content, for pasting on any page of any notebook.
struct SelectionClipboard {
    let ink: PKDrawing
    let objects: [CanvasObject]
    let assets: [AssetRecord]
    let notebookID: UUID
    let pageID: UUID
    let frame: CGRect
}

/// An area of a page, in page coordinates.
struct PageRegion: Identifiable, Equatable {
    let id = UUID()
    let pageID: UUID
    let rect: CGRect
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
    /// The next drag across a PDF page chooses the area to cut out.
    var isSelectingRegion = false
    var selectedRegion: PageRegion?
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
    @ObservationIgnored private var lastVersionAt: Date?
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

    func assetURL(_ asset: AssetRecord) -> URL? {
        document.assets.contains(asset) ? store.assetURL(notebook: id, asset: asset) : nil
    }

    /// Converts areas in a PDF's own coordinates to those of the page that shows it.
    func displayedAreas(_ areas: [CGRect], onPage index: Int) -> [CGRect] {
        guard document.pages.indices.contains(index),
              case .pdf(_, let pdfPage, let rotation) = document.pages[index].background,
              let url = backgroundContent(of: document.pages[index]).pdfURL,
              let source = PDFSourceCache.shared.source(for: url) else { return [] }
        return areas.compactMap {
            source.displayedRect($0, pageIndex: pdfPage, rotation: rotation, size: document.pages[index].size)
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

    /// The same without waiting, if everything is in memory.
    func cachedVisibleInk(of page: Page) -> [UUID: PKDrawing]? {
        var result: [UUID: PKDrawing] = [:]
        for layer in page.layers where layer.isVisible {
            guard let drawing = drawings[layer.id] else { return nil }
            result[layer.id] = drawing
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
            let subjects = Set(document.sourcePDFs.map(\.id))
            if forAllPages {
                document.defaultPaper = paper
                document.defaultBackground = nil
            }
            for index in document.pages.indices where forAllPages || document.pages[index].id == current {
                // Pages of an imported PDF keep it; paper and templates are replaced.
                let shown = document.pages[index].background.pdfAssetID
                if !(shown.map(subjects.contains) ?? false) { document.pages[index].background = .paper(paper) }
            }
        }
    }

    // MARK: Layers

    /// Chooses the layer that is written on. Not an undo step: nothing on the page changes.
    func activateLayer(_ id: UUID) {
        let page = currentPage
        guard page.activeLayerID != id, page.layerIndex(of: id) != nil else { return }
        document.updatePage(page.id) { $0.activeLayerID = id }
        hasUnsavedStructure = true
        canvas?.structureDidChange()
        autosaver.markChanged()
    }

    func addLayer() { editCurrentPage { $0.addLayer(name: $0.nextLayerName) } }

    func deleteLayer(_ id: UUID) { editCurrentPage { $0.deleteLayer(id) } }

    /// - Parameter index: counted from the back.
    func moveLayer(_ id: UUID, to index: Int) { editCurrentPage { $0.moveLayer(id, to: index) } }

    /// Name, visibility, lock or opacity.
    func updateLayer(_ id: UUID, _ change: (inout Layer) -> Void) {
        editCurrentPage { page in
            if let index = page.layerIndex(of: id) { change(&page.layers[index]) }
        }
    }

    func duplicateLayer(_ id: UUID) async {
        let page = currentPage
        guard let ink = await allInk(of: page) else { return }
        var changed = document
        var copy: LayerCopy?
        changed.updatePage(page.id) { copy = $0.duplicateLayer(id) }
        guard let copy, let drawing = ink[copy.source] else { return }
        apply(Change(document: changed, ink: [copy.copy: drawing]))
    }

    func mergeLayerDown(_ id: UUID) async {
        let page = currentPage
        guard let ink = await allInk(of: page) else { return }
        var changed = document
        var merged: LayerCopy?
        changed.updatePage(page.id) { merged = $0.mergeLayerDown(id) }
        guard let merged, let upper = ink[merged.source], let lower = ink[merged.copy] else { return }
        apply(Change(document: changed, ink: [merged.copy: lower.appending(upper)]))
    }

    private func editCurrentPage(_ change: (inout Page) -> Void) {
        let id = currentPage.id
        edit { $0.updatePage(id, change) }
    }

    // MARK: Objects

    /// Replaces a page, the ink of some of its layers and adds the files they need, as one undo step.
    func replace(_ page: Page, ink: [UUID: PKDrawing], assets: [AssetRecord] = []) {
        var changed = document
        changed.updatePage(page.id) { $0 = page }
        changed.assets += assets.filter { asset in !changed.assets.contains { $0.id == asset.id } }
        guard changed != document || !ink.isEmpty else { return }
        apply(Change(document: changed == document ? nil : changed, ink: ink))
    }

    /// Nil, with a notice to the user, when the file could not be written.
    func storeGroupInk(_ ink: PKDrawing) async -> AssetRecord? {
        do {
            return try await store.addInkAsset(ink.dataRepresentation(), to: id)
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    func groupInk(_ asset: UUID) -> PKDrawing? {
        document.assets.first { $0.id == asset }.flatMap { AssetCache.shared.drawing(at: store.assetURL(notebook: id, asset: $0)) }
    }

    /// Adds ink and objects to the active layer of the visible page and selects them.
    /// - Parameter place: turns the frame of the content and the page size into its new position
    func add(_ ink: PKDrawing, _ objects: [CanvasObject], assets: [AssetRecord], frame: CGRect, place: (Page, CGPoint) -> CGPoint) async -> Bool {
        let center: (page: Int, point: CGPoint) = canvas?.visibleCenter
            ?? (currentPageIndex, CGPoint(x: currentPage.size.width / 2, y: currentPage.size.height / 2))
        guard document.pages.indices.contains(center.page) else { return false }
        let page = document.pages[center.page]
        guard page.activeLayer.isVisible, !page.activeLayer.isLocked else {
            notice = "“\(page.activeLayer.name)” is hidden or locked. Choose another layer first."
            return false
        }
        guard let current = await drawing(for: page.activeLayerID), document.pages.contains(page) else { return false }
        var origin = place(page, center.point)
        // At least a corner must be on the page.
        origin.x = min(max(origin.x, 0), max(page.size.width - min(frame.width, 60), 0))
        origin.y = min(max(origin.y, 0), max(page.size.height - min(frame.height, 60), 0))
        let dx = origin.x - frame.minX, dy = origin.y - frame.minY
        var engine = SelectionEngine(page: page, drawings: [page.activeLayerID: current])
        let moved = objects.map { object -> CanvasObject in
            var copy = object.withFreshIDs()
            copy.x += dx
            copy.y += dy
            return copy
        }
        let selection = engine.add(ink.transformed(using: CGAffineTransform(translationX: dx, y: dy)), moved, to: page.activeLayerID)
        replace(engine.page, ink: engine.changedInk, assets: assets)
        canvas?.select(selection)
        return true
    }

    /// Inserts pages whose files are already in the package.
    func insert(_ pages: [Page], assets: [AssetRecord], at index: Int) { edit { $0.insert(pages, assets: assets, at: index) } }

    /// Uses a custom template on the current page, or on all pages without a PDF and on new ones.
    func setTemplate(_ asset: AssetRecord, forAllPages: Bool) {
        let current = currentPage.id
        edit { document in
            if !document.assets.contains(asset) { document.assets.append(asset) }
            let background = PageBackground.pdf(assetID: asset.id, pageIndex: 0, rotation: 0)
            let subjects = Set(document.sourcePDFs.map(\.id))
            if forAllPages { document.defaultBackground = background }
            for index in document.pages.indices where forAllPages || document.pages[index].id == current {
                let page = document.pages[index]
                if !(page.background.pdfAssetID.map(subjects.contains) ?? false) { document.pages[index].background = background }
            }
        }
    }

    /// Adds a page with a clip whose file is already among the assets.
    func insertPage(with clip: PDFClip, asset: AssetRecord, size: PageSize, at index: Int?, addsBlankPage: Bool) -> Int {
        var result = 0
        edit { result = $0.insertPage(with: clip, asset: asset, size: size, at: index, addsBlankPage: addsBlankPage) }
        return result
    }

    // MARK: Bookmarks

    /// - Parameter title: nil removes the bookmark.
    func setBookmark(_ title: String?, onPage id: UUID) { edit { $0.updatePage(id) { $0.bookmark = title } } }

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
        // During an undo the manager still reports the old state, so read it afterwards.
        Task { updateUndoState() }
    }

    /// Writes pending changes and returns when they are on disk or saving has failed.
    func flush() async { await autosaver.flush() }

    var hasUnsavedChanges: Bool { autosaver.hasUnsavedChanges }

    /// Keeps the state on disk as a version before it is overwritten: at the first change after opening
    /// and then every ten minutes. A failure is logged, but must not stop the actual save.
    private func keepVersionIfDue() async {
        guard lastVersionAt.map({ Date().timeIntervalSince($0) > 600 }) ?? true else { return }
        do {
            try await store.createVersion(of: id, reason: .automatic)
            lastVersionAt = Date()
        } catch {
            Log.storage.error("Version could not be saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func performSave() async throws {
        let layerIDs = unsavedInk
        let ink = drawings.filter { layerIDs.contains($0.key) }
        let structure = hasUnsavedStructure ? document : nil
        unsavedInk = []
        hasUnsavedStructure = false
        inkBeingSaved = layerIDs
        defer { inkBeingSaved = [] }
        do {
            await keepVersionIfDue()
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
