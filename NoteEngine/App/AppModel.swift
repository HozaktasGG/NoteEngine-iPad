import NoteEngineCore
import Observation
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
    private(set) var activeTabID: UUID?
    private var closedTabs: [UUID] = []

    var isSidebarVisible = true
    var isBrowserVisible = true
    var isFullScreen = false

    var alert: AppAlert?
    private(set) var activity: BlockingActivity?
    var sharedFile: SharedFile?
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

    func showLibrary(_ scope: LibraryScope) {
        destination = .library
        if library.query.scope != scope {
            library.query.scope = scope
            library.query.filter = .all
        }
        isBrowserVisible = true
    }

    // MARK: Tabs

    func open(_ id: UUID, page: Int? = nil) async {
        if tabs.contains(where: { $0.id == id }) {
            activate(id)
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
            guard !tabs.contains(where: { $0.id == id }) else { return activate(id) }
            let remembered = try? await library.index.position(of: id)
            let session = makeSession(opened, page: page ?? remembered ?? 0)
            guard !tabs.contains(where: { $0.id == id }) else { return activate(id) }
            tabs.append(session)
            closedTabs.removeAll { $0 == id }
            activate(id)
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

    func activate(_ id: UUID) {
        activeTabID = id
        destination = .library
        library.noteOpened(id)
        rememberPosition(of: id)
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
        if activeTabID == id {
            activeTabID = tabs.indices.contains(current) ? tabs[current].id : tabs.last?.id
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

    enum ExportFormat { case annotatedPDF, originalPDF, notebook, pageImage(UUID) }

    func export(_ id: UUID, as format: ExportFormat) async {
        guard let notebook = library.notebook(id) else { return }
        Trace.log("export tapped")
        if let session = tabs.first(where: { $0.id == id }) {
            await session.flush()
            Trace.log("export flushed")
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
            case .originalPDF: url = try await exporter.originalPDF(of: notebook)
            case .notebook: url = try await exporter.notebookFile(of: notebook)
            case .pageImage(let page): url = try await exporter.image(ofPage: page, in: notebook)
            }
            sharedFile = SharedFile(url: url)
            Trace.log("export shared")
        } catch {
            Trace.log("export failed \(error)")
            show(error, title: "The export failed")
        }
    }

    private func updateProgress(_ progress: Double) {
        // A late report must not bring the overlay back.
        if activity != nil { activity?.progress = progress }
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
