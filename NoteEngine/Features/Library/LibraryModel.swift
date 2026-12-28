import Foundation
import NoteEngineCore
import Observation

/// Folders and notebooks as the interface sees them. Every change goes to disk first and is shown
/// only after it succeeded.
@MainActor
@Observable
final class LibraryModel {
    private(set) var folders = FolderTree()
    private(set) var notebooks: [NotebookManifest] = []
    private(set) var damaged: [DamagedNotebook] = []
    private(set) var isLoaded = false
    var query = LibraryQuery()
    private(set) var contentMatches: [UUID: Int] = [:]
    private(set) var recentlyOpened: [UUID] = []

    @ObservationIgnored let store: WorkspaceStore
    @ObservationIgnored let index: any LocalIndexing
    /// Shows a failure to the user.
    @ObservationIgnored var report: (String, Error) -> Void = { _, _ in }
    /// Lets open editors pick up a changed title or favourite flag.
    @ObservationIgnored var onManifestChange: (NotebookManifest) -> Void = { _ in }
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?

    init(store: WorkspaceStore, index: any LocalIndexing) {
        self.store = store
        self.index = index
    }

    // MARK: Loading and querying

    func reload() async {
        do {
            let snapshot = try await store.loadLibrary()
            folders = snapshot.folders
            notebooks = snapshot.notebooks
            damaged = snapshot.damaged
        } catch {
            report("The library could not be loaded", error)
        }
        recentlyOpened = (try? await index.recentlyOpened(limit: 12)) ?? []
        isLoaded = true
        indexMissingPDFs()
    }

    var results: [NotebookManifest] {
        query.run(on: notebooks, folders: folders, contentMatches: Set(contentMatches.keys))
    }

    var active: [NotebookManifest] { notebooks.filter { !$0.isDeleted && !$0.isArchived } }

    /// Opened notebooks first, then recently changed ones.
    var recents: [NotebookManifest] {
        let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        let opened = recentlyOpened.compactMap { byID[$0] }
        let openedIDs = Set(opened.map(\.id))
        return opened + active.filter { !openedIDs.contains($0.id) }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    func noteOpened(_ id: UUID) { recentlyOpened = [id] + recentlyOpened.filter { $0 != id } }

    func notebook(_ id: UUID) -> NotebookManifest? { notebooks.first { $0.id == id } }

    /// Notebooks per folder, including subfolders.
    func count(in folder: UUID) -> Int {
        let subtree = folders.subtree(of: folder)
        return active.count { $0.folderID.map(subtree.contains) ?? false }
    }

    /// Titles match as the user types; PDF text follows a moment later from the index.
    func search(_ text: String) {
        query.searchText = text
        searchTask?.cancel()
        let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard text.count >= 2, !terms.isEmpty else {
            contentMatches = [:]
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let matches = try? await index.search(terms), !Task.isCancelled else { return }
            contentMatches = matches
        }
    }

    /// Adds PDF text to the index one notebook at a time, for new imports and after a restore.
    func indexMissingPDFs() {
        indexTask?.cancel()
        indexTask = Task(priority: .background) {
            guard let known = try? await index.indexedNotebooks() else { return }
            for notebook in notebooks where notebook.kind == .pdf && !known.contains(notebook.id) {
                guard !Task.isCancelled else { return }
                guard let text = await pdfText(of: notebook.id) else { continue }
                guard !Task.isCancelled else { return }
                try? await index.setText(text, for: notebook.id)
            }
        }
    }

    /// Text of every page of a notebook. Paper and scanned pages yield empty strings.
    private func pdfText(of id: UUID) async -> [String]? {
        guard let opened = try? await store.readNotebook(id) else { return nil }
        var texts: [UUID: [String]] = [:]
        for asset in opened.document.sourcePDFs {
            texts[asset.id] = await PDFImporter.extractText(from: store.assetURL(notebook: id, asset: asset))
        }
        return opened.document.pages.map { page in
            guard case .pdf(let asset, let number, _) = page.background, let pages = texts[asset], pages.indices.contains(number) else { return "" }
            return pages[number]
        }
    }

    /// After PDF pages were added to a notebook.
    func reindex(_ id: UUID) {
        Task(priority: .background) {
            if let text = await pdfText(of: id) { try? await index.setText(text, for: id) }
        }
    }

    // MARK: Notebooks

    /// Folder that new notebooks go to: the one being shown.
    var currentFolder: UUID? {
        if case .folder(let id) = query.scope { return id }
        return nil
    }

    func create(
        title: String, folderID: UUID?, paper: Paper, pageSize: PageSize, template: CustomTemplate? = nil
    ) async -> NotebookManifest? {
        await perform("The notebook could not be created") {
            let created = if let template {
                try await self.store.createNotebook(title: title, folderID: folderID, template: template, paper: paper)
            } else {
                try await self.store.createNotebook(title: title, folderID: folderID, paper: paper, pageSize: pageSize)
            }
            self.replace(created)
            return created
        }
    }

    func add(_ notebook: NotebookManifest) {
        replace(notebook)
        indexMissingPDFs()
    }

    func rename(_ id: UUID, to title: String) async {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        await update([id]) { $0.title = title }
    }

    func toggleFavorite(_ id: UUID) async { await update([id]) { $0.isFavorite.toggle() } }

    func setArchived(_ isArchived: Bool, _ ids: Set<UUID>) async { await update(ids) { $0.isArchived = isArchived } }

    func move(_ ids: Set<UUID>, to folderID: UUID?) async { await update(ids) { $0.folderID = folderID } }

    func moveToTrash(_ ids: Set<UUID>) async {
        let now = Date.documentNow
        await update(ids) { $0.deletedAt = now }
    }

    func restore(_ ids: Set<UUID>) async { await update(ids) { $0.deletedAt = nil } }

    func duplicate(_ ids: Set<UUID>) async {
        for id in ids {
            await perform("The notebook could not be duplicated") {
                self.add(try await self.store.duplicateNotebook(id))
            }
        }
    }

    func deletePermanently(_ ids: Set<UUID>) async {
        for id in ids {
            await perform("The notebook could not be deleted") {
                try await self.store.purge(id)
                self.notebooks.removeAll { $0.id == id }
                try? await self.index.remove(id)
            }
        }
    }

    func purgeExpired() async {
        for id in (try? await store.purgeExpired()) ?? [] { try? await index.remove(id) }
    }

    private func update(_ ids: Set<UUID>, _ change: @escaping @Sendable (inout NotebookManifest) -> Void) async {
        for id in ids {
            await perform("The change could not be saved") {
                self.replace(try await self.store.updateManifest(id, change))
            }
        }
    }

    /// Takes over a manifest that is already on disk.
    func replace(_ notebook: NotebookManifest) {
        if let index = notebooks.firstIndex(where: { $0.id == notebook.id }) {
            notebooks[index] = notebook
        } else {
            notebooks.append(notebook)
        }
        onManifestChange(notebook)
    }

    // MARK: Folders

    func saveFolder(_ folder: Folder) async {
        await changeFolders { tree in
            if tree[folder.id] == nil { tree.add(folder) } else { tree.update(folder.id) { $0 = folder } }
        }
    }

    func updateFolder(_ id: UUID, _ change: (inout Folder) -> Void) async {
        await changeFolders { $0.update(id, change) }
    }

    func moveFolder(_ id: UUID, into parent: UUID?) async { await changeFolders { $0.move(id, into: parent) } }

    func moveFolder(_ id: UUID, _ edge: FolderTree.Edge, _ target: UUID) async {
        await changeFolders { $0.move(id, edge, target) }
    }

    /// Deletes a folder with its subfolders. The notebooks inside move to Recently Deleted.
    func deleteFolder(_ id: UUID) async {
        let removed = folders.subtree(of: id)
        let affected = Set(notebooks.filter { $0.folderID.map(removed.contains) ?? false && !$0.isDeleted }.map(\.id))
        await moveToTrash(affected)
        await changeFolders { $0.remove(id) }
        if let current = currentFolder, removed.contains(current) { query.scope = .all }
    }

    private func changeFolders(_ change: (inout FolderTree) -> Void) async {
        let previous = folders
        var changed = folders
        change(&changed)
        guard changed != previous else { return }
        folders = changed // Shown at once so that drag and drop feels direct; undone if saving fails.
        do {
            try await store.saveFolders(changed)
        } catch {
            folders = previous
            report("The folders could not be saved", error)
        }
    }

    @discardableResult
    private func perform<T>(_ failure: String, _ work: () async throws -> T) async -> T? {
        do {
            return try await work()
        } catch {
            report(failure, error)
            return nil
        }
    }
}
