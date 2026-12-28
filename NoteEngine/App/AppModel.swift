import NoteEngineCore
import Observation
import PencilKit
import SwiftUI
import UIKit

enum Destination: Hashable {
    case home
    case library
    case settings
}

struct AppAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let notebookID: UUID
    let page: Int
}

/// A running operation that blocks the interface (backup, restore, export, import).
struct BlockingActivity: Equatable {
    var title: String
    /// Nil while the amount of work is unknown.
    var progress: Double?
}

/// Application state and the operations that span several features.
@MainActor
@Observable
final class AppModel {
    let library: LibraryModel
    var settings: AppSettings { didSet { if settings != oldValue { settingsSaver.markChanged() } } }

    var destination = Destination.home
    private(set) var tabs: [NotebookSession] = []
    /// Notebooks on screen: one, or two side by side.
    private(set) var panes: [UUID] = []
    private var focusedPane = 0
    /// The notebook that toolbar, menus and keyboard shortcuts act on.
    var activeTabID: UUID? { panes.indices.contains(focusedPane) ? panes[focusedPane] : panes.first }
    private var closedTabs: [UUID] = []

    var isSidebarVisible = true
    var isBrowserVisible = true
    var isFullScreen = false

    var alert: AppAlert?
    private(set) var activity: BlockingActivity?
    var sharedFile: SharedFile?
    /// Confirms something that happened out of sight, with a way to get there.
    var toast: Toast?
    private(set) var clipboard: SelectionClipboard?
    private(set) var templates: [CustomTemplate] = []
    /// Where the last clip went; offered first for the next one.
    private(set) var lastClipTarget: UUID?
    var isCreatingNotebook = false
    var isImporting = false

    @ObservationIgnored let store: WorkspaceStore
    @ObservationIgnored let thumbnails: ThumbnailService
    @ObservationIgnored private var settingsSaver: Autosaver!

    init(store: WorkspaceStore, index: any LocalIndexing) {
        self.store = store
        library = LibraryModel(store: store, index: index)
        settings = AppSettings()
        thumbnails = ThumbnailService(store: store)
        settingsSaver = Autosaver(pause: .milliseconds(500)) { [weak self] in
            guard let self else { return }
            try await self.store.saveSettings(self.settings)
        }
        library.report = { [weak self] title, error in self?.show(error, title: title) }
        library.onManifestChange = { [weak self] manifest in
            self?.tabs.first { $0.id == manifest.id }?.adopt(manifest)
        }
    }

    func start() async {
        TemporaryFiles.removeAll()
        settings = await store.loadSettings()
        await library.purgeExpired()
        await library.reload()
        templates = await store.templates()
        if !library.damaged.isEmpty {
            alert = AppAlert(
                title: "\(library.damaged.count) notebook(s) could not be read",
                message: "Their files were left untouched. You can restore them from a backup in Settings.")
        }
    }

    func show(_ error: Error, title: String) {
        guard !(error is CancellationError) else { return }
        alert = AppAlert(title: title, message: error.localizedDescription)
    }

    // MARK: Navigation

    var activeSession: NotebookSession? { tabs.first { $0.id == activeTabID } }
    var visibleSessions: [NotebookSession] { panes.compactMap { id in tabs.first { $0.id == id } } }
    var isSplit: Bool { panes.count == 2 }

    func showLibrary(_ scope: LibraryScope) {
        destination = .library
        if library.query.scope != scope {
            library.query.scope = scope
            library.query.filter = .all
        }
        isBrowserVisible = true
    }

    // MARK: Tabs

    /// - Parameter beside: shows the notebook next to the current one instead of replacing it.
    func open(_ id: UUID, page: Int? = nil, beside: Bool = false) async {
        if tabs.contains(where: { $0.id == id }) {
            activate(id, beside: beside)
            if let page, let session = activeSession {
                session.currentPageIndex = page
                if let canvas = session.canvas {
                    canvas.scroll(toPage: page, animated: true)
                } else {
                    session.viewport = nil // The new canvas then starts at `currentPageIndex`.
                }
            }
            return
        }
        do {
            let opened = try await store.openNotebook(id)
            // A second tap while the notebook was loading must not open it twice.
            guard !tabs.contains(where: { $0.id == id }) else { return activate(id, beside: beside) }
            let remembered = try? await library.index.position(of: id)
            let session = makeSession(opened, page: page ?? remembered ?? 0)
            guard !tabs.contains(where: { $0.id == id }) else { return activate(id, beside: beside) }
            tabs.append(session)
            closedTabs.removeAll { $0 == id }
            activate(id, beside: beside)
            if opened.wasRecovered {
                alert = AppAlert(
                    title: "Notebook recovered",
                    message: "The latest page list was damaged, so the previous version was opened. Handwriting files were kept.")
            }
        } catch {
            show(error, title: "The notebook could not be opened")
        }
    }

    private func makeSession(_ opened: OpenedNotebook, page: Int) -> NotebookSession {
        let session = NotebookSession(opened: opened, store: store)
        session.currentPageIndex = min(max(page, 0), opened.document.pages.count - 1)
        session.onSaved = { [weak self] manifest in self?.library.replace(manifest) }
        return session
    }

    /// Replaces an open notebook's content with an earlier version. The tab stays where it is and
    /// starts a new undo history.
    func restore(_ version: NotebookVersion, in session: NotebookSession) async -> Bool {
        await session.flush()
        guard !session.hasUnsavedChanges else {
            alert = AppAlert(title: "Not restored", message: "The latest changes could not be saved, so nothing was replaced.")
            return false
        }
        do {
            library.replace(try await store.restoreVersion(version, of: session.id))
            let opened = try await store.openNotebook(session.id)
            guard let index = tabs.firstIndex(where: { $0 === session }) else { return true }
            tabs[index] = makeSession(opened, page: session.currentPageIndex)
            return true
        } catch {
            show(error, title: "The version could not be restored")
            return false
        }
    }

    func activate(_ id: UUID, beside: Bool = false) {
        if let pane = panes.firstIndex(of: id) {
            focusedPane = pane
        } else if beside, let current = activeTabID {
            panes = [current, id]
            focusedPane = 1
            isBrowserVisible = false // Two pages need the width.
        } else if panes.isEmpty {
            panes = [id]
            focusedPane = 0
        } else {
            panes[focusedPane] = id
        }
        destination = .library
        library.noteOpened(id)
        rememberPosition(of: id)
    }

    /// A touch in one half of the split workspace makes it the active one.
    func focus(_ id: UUID) {
        if let pane = panes.firstIndex(of: id), pane != focusedPane { focusedPane = pane }
    }

    /// Leaves the split workspace. The notebook that goes away stays open as a tab.
    func closeSplit(keeping id: UUID? = nil) {
        guard isSplit, let kept = id ?? activeTabID else { return }
        panes = [kept]
        focusedPane = 0
    }

    func swapPanes() {
        guard isSplit else { return }
        panes.reverse()
        focusedPane = 1 - focusedPane
    }

    func close(_ id: UUID) async {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let session = tabs[index]
        await session.flush()
        guard !session.hasUnsavedChanges else {
            // Closing now would lose work. The tab stays open and keeps retrying.
            alert = AppAlert(
                title: "“\(session.manifest.title)” is not saved yet",
                message: "The last changes could not be written. Free some storage and try again.")
            return
        }
        rememberPosition(of: id)
        guard let current = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: current)
        closedTabs.append(id)
        guard let pane = panes.firstIndex(of: id) else { return }
        panes.remove(at: pane)
        focusedPane = 0
        if panes.isEmpty {
            let next = tabs.indices.contains(current) ? tabs[current].id : tabs.last?.id
            panes = next.map { [$0] } ?? []
            isFullScreen = false
        }
    }

    var canReopenTab: Bool { closedTabs.contains { library.notebook($0)?.isDeleted == false } }

    func reopenClosedTab() async {
        while let id = closedTabs.popLast() {
            if library.notebook(id)?.isDeleted == false { return await open(id) }
        }
    }

    private func rememberPosition(of id: UUID) {
        guard let session = tabs.first(where: { $0.id == id }) else { return }
        let page = session.currentPageIndex, index = library.index
        Task { try? await index.setPosition(page, of: id) }
    }

    /// Notebooks must be closed before their files are deleted or replaced.
    /// - Returns: false when one of them still has unsaved changes.
    private func closeTabs(_ ids: Set<UUID>) async -> Bool {
        for id in ids where tabs.contains(where: { $0.id == id }) { await close(id) }
        return !tabs.contains { ids.contains($0.id) }
    }

    func moveToTrash(_ ids: Set<UUID>) async {
        guard await closeTabs(ids) else { return }
        await library.moveToTrash(ids)
    }

    func deleteFolder(_ id: UUID) async {
        let subtree = library.folders.subtree(of: id)
        let affected = library.notebooks.filter { $0.folderID.map(subtree.contains) ?? false }.map(\.id)
        guard await closeTabs(Set(affected)) else { return }
        await library.deleteFolder(id)
    }

    // MARK: Saving

    func saveEverything() async {
        for session in tabs {
            rememberPosition(of: session.id)
            await session.flush()
        }
        await settingsSaver.flush()
    }

    /// iPadOS may suspend or terminate the app at any time after it left the screen, so ask for the
    /// time needed to finish writing.
    func enterBackground() {
        let application = UIApplication.shared
        var identifier = UIBackgroundTaskIdentifier.invalid
        identifier = application.beginBackgroundTask(withName: "Save notebooks") {
            application.endBackgroundTask(identifier)
            identifier = .invalid
        }
        Task {
            await saveEverything()
            if identifier != .invalid { application.endBackgroundTask(identifier) }
            identifier = .invalid
        }
    }

    // MARK: Import and export

    /// Imports PDFs and `.noteengine` files from Files, the share sheet or drag and drop.
    func importFiles(_ urls: [URL], into folderID: UUID? = nil) async {
        let folder = folderID ?? library.currentFolder
        var imported: [NotebookManifest] = []
        for url in urls {
            activity = BlockingActivity(title: "Importing \(url.lastPathComponent)")
            do {
                let notebook = switch url.pathExtension.lowercased() {
                case "pdf":
                    try await PDFImporter.importPDF(
                        at: url, folderID: folder, defaultPaper: settings.defaultPaper, into: store)
                case "noteengine":
                    try await url.withSecurityScope { try await store.importNotebook(from: url, folderID: folder) }
                default:
                    throw NoteEngineError.invalidArchive("this file type is not supported.")
                }
                library.add(notebook)
                imported.append(notebook)
            } catch {
                show(error, title: "“\(url.lastPathComponent)” could not be imported")
            }
            removeInboxCopy(url)
        }
        activity = nil
        if imported.count == 1 { await open(imported[0].id) }
        if imported.count > 1 { showLibrary(folder.map(LibraryScope.folder) ?? .all) }
    }

    /// Files opened from another app are first copied into Documents/Inbox.
    private func removeInboxCopy(_ url: URL) {
        let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox").standardizedFileURL.path
        if url.standardizedFileURL.path.hasPrefix(inbox + "/") { try? FileManager.default.removeItem(at: url) }
    }

    enum ExportFormat { case annotatedPDF, originalPDF, notebook, pageImage(UUID), selectedPages(Set<UUID>) }

    func export(_ id: UUID, as format: ExportFormat) async {
        guard let notebook = library.notebook(id) else { return }
        if let session = tabs.first(where: { $0.id == id }) {
            await session.flush()
            guard !session.hasUnsavedChanges else {
                alert = AppAlert(title: "Export stopped", message: "The latest changes could not be saved, so the export would be incomplete.")
                return
            }
        }
        activity = BlockingActivity(title: "Exporting “\(notebook.title)”")
        defer { activity = nil }
        let exporter = NotebookExporter(store: store)
        do {
            let url: URL
            switch format {
            case .annotatedPDF:
                url = try await exporter.annotatedPDF(of: notebook) { progress in
                    Task { @MainActor [weak self] in self?.updateProgress(progress) }
                }
            case .selectedPages(let pages):
                url = try await exporter.annotatedPDF(of: notebook, pages: pages) { progress in
                    Task { @MainActor [weak self] in self?.updateProgress(progress) }
                }
            case .originalPDF: url = try await exporter.originalPDF(of: notebook)
            case .notebook: url = try await exporter.notebookFile(of: notebook)
            case .pageImage(let page): url = try await exporter.image(ofPage: page, in: notebook)
            }
            sharedFile = SharedFile(url: url)
        } catch {
            show(error, title: "The export failed")
        }
    }

    private func updateProgress(_ progress: Double) {
        // A late report must not bring the overlay back.
        if activity != nil { activity?.progress = progress }
    }

    // MARK: Clips

    enum ClipTarget: Hashable {
        case notebook(UUID)
        case newNotebook(title: String)
    }

    /// Cuts an area out of a PDF page and puts it on a new page of a notebook, with room for the
    /// solution below it.
    func insertClip(_ region: PageRegion, of session: NotebookSession, into target: ClipTarget, addsBlankPage: Bool) async -> Bool {
        guard let index = session.document.pageIndex(of: region.pageID) else { return false }
        let page = session.document.pages[index], source = session.manifest
        activity = BlockingActivity(title: "Cutting out")
        defer { activity = nil }
        do {
            let (file, size) = try await PDFClipper.makeClip(
                of: page, area: region.rect, named: "\(source.title) page \(index + 1)"
            ) { id in session.document.assets.first { $0.id == id }.flatMap(session.assetURL) }
            defer { try? FileManager.default.removeItem(at: file) }
            let makeClip: @Sendable (UUID) -> PDFClip = { asset in
                PDFClip(
                    assetID: asset, sourceNotebookID: source.id, sourcePageID: page.id, sourceTitle: source.title,
                    sourcePageNumber: index + 1)
            }

            let id: UUID
            var isNew = false
            switch target {
            case .notebook(let existing):
                id = existing
            case .newNotebook(let title):
                let notebook = try await store.createNotebook(
                    title: title, folderID: source.folderID, paper: settings.defaultPaper, pageSize: settings.defaultPageSize)
                library.add(notebook)
                id = notebook.id
                isNew = true
            }

            var pageIndex: Int
            if let open = tabs.first(where: { $0.id == id }) {
                let asset = try await store.addAsset(from: file, originalName: file.lastPathComponent, to: id)
                // In the lecture itself, the exercise goes right behind its page.
                pageIndex = open.insertPage(
                    with: makeClip(asset.id), asset: asset, size: size, at: open === session ? index + 1 : nil, addsBlankPage: addsBlankPage)
            } else {
                let manifest = try await store.insertPage(
                    withClip: file, size: size, into: id, addsBlankPage: addsBlankPage, replacesFirstPage: isNew, clip: makeClip)
                library.replace(manifest)
                pageIndex = manifest.pageCount - (addsBlankPage ? 2 : 1)
            }
            lastClipTarget = id
            toast = Toast(text: "Added to “\(library.notebook(id)?.title ?? "notebook")”", notebookID: id, page: pageIndex)
            return true
        } catch {
            show(error, title: "The area could not be cut out")
            return false
        }
    }

    // MARK: Pages

    /// Copies pages, with ink, layers and objects, to the end of another notebook or into a new one.
    func copyPages(_ ids: Set<UUID>, of session: NotebookSession, into target: ClipTarget) async {
        await session.flush()
        guard !session.hasUnsavedChanges else {
            alert = AppAlert(title: "Not copied", message: "The latest changes could not be saved, so the copy would be incomplete.")
            return
        }
        activity = BlockingActivity(title: "Copying pages")
        defer { activity = nil }
        let pages = session.document.pages.map(\.id).filter(ids.contains)
        do {
            let id: UUID
            var first = 0
            switch target {
            case .newNotebook(let title):
                let notebook = try await store.createNotebook(title: title, folderID: session.manifest.folderID, copying: pages, of: session.id)
                library.add(notebook)
                id = notebook.id
            case .notebook(let existing):
                id = existing
                if let open = tabs.first(where: { $0.id == id }) {
                    let prepared = try await store.preparePages(pages, of: session.id, for: id)
                    first = open.document.pages.count
                    open.insert(prepared.pages, assets: prepared.assets, at: first)
                } else {
                    let manifest = try await store.copyPages(pages, of: session.id, into: id)
                    library.replace(manifest)
                    first = manifest.pageCount - pages.count
                }
                library.reindex(id)
            }
            toast = Toast(
                text: "\(pages.count) page\(pages.count == 1 ? "" : "s") copied to “\(library.notebook(id)?.title ?? "notebook")”", notebookID: id, page: first)
        } catch {
            show(error, title: "The pages could not be copied")
        }
    }

    /// Adds all pages of a PDF behind the current page.
    func insertPDF(_ url: URL, into session: NotebookSession) async {
        activity = BlockingActivity(title: "Adding \(url.lastPathComponent)")
        defer { activity = nil }
        do {
            try await url.withSecurityScope {
                let sizes = await Task.detached { PDFSource(url: url)?.pageSizes }.value
                guard let sizes else { throw NoteEngineError.invalidPDF }
                let asset = try await store.addAsset(from: url, originalName: url.lastPathComponent, to: session.id)
                let pages = sizes.enumerated().map { Page(size: $1, background: .pdf(assetID: asset.id, pageIndex: $0, rotation: 0)) }
                let index = session.currentPageIndex + 1
                session.insert(pages, assets: [asset], at: index)
                session.canvas?.scroll(toPage: index, animated: true)
            }
            await session.flush()
            library.reindex(session.id)
        } catch {
            show(error, title: "The PDF could not be added")
        }
    }

    // MARK: Pictures and clipboard

    func insertPicture(_ data: Data, named name: String, into session: NotebookSession) async {
        do {
            let picture = try await Task.detached { try AssetImporter.preparePicture(data, named: name) }.value
            defer { try? FileManager.default.removeItem(at: picture.url) }
            let asset = try await store.addAsset(from: picture.url, originalName: name, to: session.id)
            // At most half the page wide, so that there is room to write next to it.
            let page = session.currentPage.size
            let factor = min(1, min(page.width / 2, 400) / picture.size.width, min(page.height / 2, 400) / picture.size.height)
            let object = CanvasObject(
                type: ImageObject.objectType, x: 0, y: 0, width: picture.size.width * factor, height: picture.size.height * factor,
                payload: ImageObject(assetID: asset.id).payload)
            settings.tools.select(.objects)
            _ = await session.add(PKDrawing(), [object], assets: [asset], frame: object.boundingBox) { _, center in
                CGPoint(x: center.x - object.width / 2, y: center.y - object.height / 2)
            }
        } catch {
            show(error, title: "The picture could not be added")
        }
    }

    func copy(_ content: SelectionClipboard) {
        clipboard = content
        toast = nil
    }

    func paste(into session: NotebookSession) async {
        guard let clipboard else { return }
        do {
            try await store.shareAssets(clipboard.assets, of: clipboard.notebookID, with: session.id)
            settings.tools.select(.objects)
            _ = await session.add(clipboard.ink, clipboard.objects, assets: clipboard.assets, frame: clipboard.frame) { page, center in
                // Next to the original on the same page, in the same place on another, in view on a whiteboard.
                if page.id == clipboard.pageID { return CGPoint(x: clipboard.frame.minX + 16, y: clipboard.frame.minY + 16) }
                return page.size.isBoard ? CGPoint(x: center.x - clipboard.frame.width / 2, y: center.y - clipboard.frame.height / 2) : clipboard.frame.origin
            }
        } catch {
            show(error, title: "The selection could not be pasted")
        }
    }

    // MARK: Paper templates

    func addTemplate(from url: URL) async -> CustomTemplate? {
        do {
            return try await url.withSecurityScope {
                let (file, size) = try await AssetImporter.makeTemplate(from: url)
                defer { try? FileManager.default.removeItem(at: file) }
                let template = CustomTemplate(name: url.deletingPathExtension().lastPathComponent, size: size)
                try await store.addTemplate(template, file: file)
                templates = await store.templates()
                return template
            }
        } catch {
            show(error, title: "The template could not be added")
            return nil
        }
    }

    func renameTemplate(_ template: CustomTemplate, to name: String) async {
        do { try await store.renameTemplate(template, to: name) } catch { show(error, title: "The template could not be renamed") }
        templates = await store.templates()
    }

    func deleteTemplate(_ template: CustomTemplate) async {
        do { try await store.deleteTemplate(template.id) } catch { show(error, title: "The template could not be deleted") }
        templates = await store.templates()
    }

    func applyTemplate(_ template: CustomTemplate, to session: NotebookSession, allPages: Bool) async {
        do {
            let known = session.document.assets.first { $0.isTemplate == true && $0.originalName == template.name }
            let asset = if let known { known } else {
                try await store.addAsset(from: store.templateURL(template.id), originalName: template.name, to: session.id, isTemplate: true)
            }
            session.setTemplate(asset, forAllPages: allPages)
        } catch {
            show(error, title: "The template could not be used")
        }
    }

    /// Goes back to the page a clip was taken from.
    func openSource(of clip: PDFClip) async {
        guard library.notebook(clip.sourceNotebookID)?.isDeleted == false else {
            alert = AppAlert(
                title: "Source not available", message: "“\(clip.sourceTitle)” was deleted or is on another device. The clip itself is complete.")
            return
        }
        // The clip stays on screen: the source opens beside it, or replaces the other half.
        if isSplit && !panes.contains(clip.sourceNotebookID) { focusedPane = 1 - focusedPane }
        await open(clip.sourceNotebookID, beside: !isSplit && activeTabID != clip.sourceNotebookID)
        guard let session = tabs.first(where: { $0.id == clip.sourceNotebookID }),
              let page = session.document.pageIndex(of: clip.sourcePageID) else {
            alert = AppAlert(title: "Page not found", message: "The page was removed from “\(clip.sourceTitle)”.")
            return
        }
        await open(session.id, page: page)
    }

    // MARK: Backup

    /// Creates a backup in the temporary directory; the caller lets the user choose where it goes.
    func createBackup() async -> URL? {
        await saveEverything()
        guard !tabs.contains(where: \.hasUnsavedChanges) else {
            alert = AppAlert(title: "Backup stopped", message: "Some changes could not be saved yet, so the backup would be incomplete.")
            return nil
        }
        activity = BlockingActivity(title: "Creating backup", progress: 0)
        defer { activity = nil }
        do {
            let day = Date().formatted(.iso8601.year().month().day())
            let url = try TemporaryFiles.url(named: "NoteEngine \(day)", extension: BackupInfo.fileExtension)
            _ = try await store.createBackup(at: url, appVersion: AppInfo.version) { progress in
                Task { @MainActor [weak self] in self?.updateProgress(progress) }
            }
            return url
        } catch {
            show(error, title: "The backup failed")
            return nil
        }
    }

    func inspectBackup(_ url: URL) async -> BackupInfo? {
        activity = BlockingActivity(title: "Checking backup")
        defer { activity = nil }
        do {
            return try await url.withSecurityScope { try await store.inspectBackup(at: url) }
        } catch {
            show(error, title: "This backup cannot be used")
            return nil
        }
    }

    func restoreBackup(_ url: URL, mode: RestoreMode) async {
        guard await closeTabs(Set(tabs.map(\.id))) else { return }
        activity = BlockingActivity(title: "Restoring backup")
        defer { activity = nil }
        do {
            let summary = try await url.withSecurityScope { try await store.restoreBackup(from: url, mode: mode) }
            if let restored = summary.settings { settings = restored }
            await library.reload()
            templates = await store.templates()
            alert = AppAlert(title: "Backup restored", message: Self.describe(summary))
        } catch {
            show(error, title: "The backup could not be restored")
        }
    }

    private static func describe(_ summary: RestoreSummary) -> String {
        var parts = ["\(summary.restored) restored"]
        if summary.addedAsCopy > 0 { parts.append("\(summary.addedAsCopy) added as a separate copy") }
        if summary.unchanged > 0 { parts.append("\(summary.unchanged) already up to date") }
        if summary.movedToTrash > 0 { parts.append("\(summary.movedToTrash) previous moved to Recently Deleted") }
        return parts.joined(separator: ", ") + "."
    }
}
