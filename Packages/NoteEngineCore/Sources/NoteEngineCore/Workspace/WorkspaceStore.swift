import Foundation

/// The only owner of files in the workspace directory. Being an actor, it runs file work off the
/// main thread and serializes it, so a backup can never observe a half-applied operation.
///
/// New packages are assembled in `.staging` and renamed into place, so an interrupted import or
/// duplicate leaves no broken notebook behind.
public actor WorkspaceStore {
    public nonisolated let root: URL
    nonisolated let notebooksDirectory: URL
    private let stagingDirectory: URL
    private let libraryURL: URL
    private let settingsURL: URL
    private let fileManager = FileManager.default

    /// Notebooks stay in Recently Deleted for this long.
    public static let trashRetention: TimeInterval = 30 * 24 * 60 * 60

    public init(root: URL) throws {
        self.root = root
        notebooksDirectory = root.appendingPathComponent("Notebooks", isDirectory: true)
        stagingDirectory = root.appendingPathComponent(".staging", isDirectory: true)
        libraryURL = root.appendingPathComponent("library.json")
        settingsURL = root.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: notebooksDirectory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: stagingDirectory)
    }

    // MARK: Library

    public func loadLibrary() throws -> LibrarySnapshot {
        var notebooks: [NotebookManifest] = []
        var damaged: [DamagedNotebook] = []
        for url in try packageURLs() {
            do {
                notebooks.append(try readOrRebuildManifest(at: url))
            } catch {
                damaged.append(DamagedNotebook(url: url, reason: error.localizedDescription))
            }
        }
        return LibrarySnapshot(folders: try readFolders(), notebooks: notebooks, damaged: damaged)
    }

    public func saveFolders(_ tree: FolderTree) throws {
        try AtomicFile.write(DocumentCoding.encode(LibraryFile(folders: tree.folders)), to: libraryURL, keepPrevious: true)
    }

    private func readFolders() throws -> FolderTree {
        guard fileManager.fileExists(atPath: libraryURL.path) else { return FolderTree() }
        do {
            return FolderTree(try AtomicFile.readRecovering(libraryURL) {
                try SchemaMigrator.library.decode(LibraryFile.self, from: $0)
            }.value.folders)
        } catch let error as NoteEngineError where error.isVersionMismatch {
            throw error // Continuing would overwrite the newer file on the next folder change.
        } catch {
            // Both copies are unreadable. Set the damaged file aside and start with no folders.
            let aside = root.appendingPathComponent("library.damaged-\(Int(Date().timeIntervalSince1970)).json")
            try fileManager.moveItem(at: libraryURL, to: aside)
            return FolderTree()
        }
    }

    private func packageURLs() throws -> [URL] {
        try fileManager.contentsOfDirectory(at: notebooksDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == NotebookPackage.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func readOrRebuildManifest(at url: URL) throws -> NotebookManifest {
        guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else {
            throw NoteEngineError.unreadable(url.lastPathComponent)
        }
        let package = NotebookPackage(url: url)
        do {
            var manifest = try package.readManifest().value
            manifest.id = id // The directory name is authoritative; it is what every path is built from.
            return manifest
        } catch let error as NoteEngineError where error.isVersionMismatch {
            throw error
        } catch {
            // The pages are what matters. If they are intact, give the notebook a fresh manifest.
            let document = try package.readDocument().value
            let kind: NotebookKind = document.pages.contains { $0.background.pdfAssetID != nil } ? .pdf : .notebook
            let manifest = NotebookManifest(
                id: id, title: "Recovered notebook", kind: kind, pageCount: document.pages.count)
            try package.writeManifest(manifest)
            return manifest
        }
    }

    // MARK: Settings

    public func loadSettings() -> AppSettings {
        (try? AtomicFile.readRecovering(settingsURL) { try DocumentCoding.decode(AppSettings.self, from: $0) }.value)
            ?? AppSettings()
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try AtomicFile.write(DocumentCoding.encode(settings), to: settingsURL, keepPrevious: true)
    }

    // MARK: Creating notebooks

    public func createNotebook(
        title: String, folderID: UUID?, paper: Paper, pageSize: PageSize
    ) throws -> NotebookManifest {
        guard pageSize.isValid else { throw NoteEngineError.fileOperation("invalid page size") }
        let document = NotebookDocument(
            pages: [Page(size: pageSize, background: .paper(paper))], defaultPaper: paper, defaultPageSize: pageSize)
        return try install(NotebookManifest(title: title, folderID: folderID, pageCount: 1)) { package in
            try package.writeDocument(document)
        }
    }

    /// Copies the PDF into a new notebook with one page per PDF page. The copy is never modified;
    /// annotations are stored separately.
    /// - Parameter pageSizes: displayed size of every page, measured by the caller's PDF framework.
    public func importPDF(
        from source: URL, title: String, folderID: UUID?, pageSizes: [PageSize], defaultPaper: Paper
    ) throws -> NotebookManifest {
        guard let first = pageSizes.first, pageSizes.allSatisfy(\.isValid) else { throw NoteEngineError.invalidPDF }
        let asset = AssetRecord(fileExtension: "pdf", originalName: source.lastPathComponent)
        let document = NotebookDocument(
            pages: pageSizes.enumerated().map { index, size in
                Page(size: size, background: .pdf(assetID: asset.id, pageIndex: index, rotation: 0))
            },
            assets: [asset], defaultPaper: defaultPaper, defaultPageSize: first)
        return try install(
            NotebookManifest(title: title, kind: .pdf, folderID: folderID, pageCount: pageSizes.count)
        ) { package in
            try fileManager.copyItem(at: source, to: package.assetURL(asset))
            try package.writeDocument(document)
        }
    }

    public func duplicateNotebook(_ id: UUID) throws -> NotebookManifest {
        let source = try package(id)
        let original = try readOrRebuildManifest(at: source.url)
        var document = try source.readDocument().value
        var copies: [LayerCopy] = []
        document.pages = document.pages.map { page in
            let (copy, layers) = page.copyWithFreshIDs()
            copies += layers
            return copy
        }
        var manifest = NotebookManifest(
            title: original.title + " copy", kind: original.kind, folderID: original.folderID,
            pageCount: document.pages.count)
        manifest.tags = original.tags
        return try install(manifest) { package in
            for asset in document.assets {
                try fileManager.copyItem(at: source.assetURL(asset), to: package.assetURL(asset))
            }
            try package.copyInk(copies, from: source)
            try package.writeDocument(document)
        }
    }

    private func install(
        _ manifest: NotebookManifest, build: (NotebookPackage) throws -> Void
    ) throws -> NotebookManifest {
        let staged = NotebookPackage(url: try makeStagingDirectory())
        defer { try? fileManager.removeItem(at: staged.url) }
        try staged.createDirectories()
        try build(staged)
        try staged.writeManifest(manifest)
        try fileManager.moveItem(at: staged.url, to: packageURL(manifest.id))
        return manifest
    }

    private func makeStagingDirectory() throws -> URL {
        let url = stagingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Editing notebooks

    @discardableResult
    public func updateManifest(
        _ id: UUID, _ change: @Sendable (inout NotebookManifest) -> Void
    ) throws -> NotebookManifest {
        let package = try package(id)
        var manifest = try readOrRebuildManifest(at: package.url)
        change(&manifest)
        manifest.id = id
        try package.writeManifest(manifest)
        return manifest
    }

    /// Reads a notebook without changing anything on disk. Safe while an editor has it open.
    public func readNotebook(_ id: UUID) throws -> OpenedNotebook {
        let package = try package(id)
        let (document, recovered) = try package.readDocument()
        return OpenedNotebook(
            manifest: try readOrRebuildManifest(at: package.url), document: document, wasRecovered: recovered)
    }

    /// Opens a notebook for editing and tidies its package. Only an editor may call this, once per
    /// editing session: it deletes ink of removed pages, which an open editor can still undo.
    public func openNotebook(_ id: UUID) throws -> OpenedNotebook {
        let package = try package(id)
        let opened = try readNotebook(id)
        try package.createDirectories()
        // After a recovery the page list may be older than the ink files; deleting "orphans" then
        // would destroy pages the user could still get back.
        if !opened.wasRecovered { package.removeOrphans(keeping: opened.document) }
        guard opened.manifest.pageCount != opened.document.pages.count else { return opened }
        let manifest = try updateManifest(id) { $0.pageCount = opened.document.pages.count }
        return OpenedNotebook(manifest: manifest, document: opened.document, wasRecovered: opened.wasRecovered)
    }

    /// Persists an editor's pending changes. Ink is written before the page structure, so the
    /// structure never refers to a drawing that is still missing.
    @discardableResult
    public func save(notebook id: UUID, document: NotebookDocument?, ink: [UUID: Data]) throws -> NotebookManifest {
        let package = try package(id)
        for (layerID, payload) in ink { try package.writeInk(payload, for: layerID) }
        if let document {
            try NotebookPackage.validate(document)
            try package.writeDocument(document)
        }
        return try updateManifest(id) { manifest in
            manifest.modifiedAt = .documentNow
            if let document { manifest.pageCount = document.pages.count }
        }
    }

    public func readInk(notebook id: UUID, layer: UUID) throws -> Data? { try package(id).readInk(layer) }

    /// Stores ink of a group as an asset, in the format of the ink files.
    public func addInkAsset(_ payload: Data, to id: UUID) throws -> AssetRecord {
        let package = try package(id)
        try package.createDirectories()
        let asset = AssetRecord(fileExtension: "ink", originalName: "Group")
        try AtomicFile.write(InkFile.wrap(payload), to: package.assetURL(asset))
        return asset
    }

    /// Reads ink stored by `addInkAsset`. Usable on any thread.
    public nonisolated static func readInkAsset(at url: URL) throws -> Data { try InkFile.unwrap(Data(contentsOf: url)) }

    public func copyInk(notebook id: UUID, _ copies: [LayerCopy]) throws {
        let package = try package(id)
        try package.copyInk(copies, from: package)
    }

    public nonisolated func assetURL(notebook id: UUID, asset: AssetRecord) -> URL {
        NotebookPackage(url: packageURL(id)).assetURL(asset)
    }

    // MARK: Templates

    private var templateStore: TemplateStore {
        TemplateStore(directory: root.appendingPathComponent(TemplateStore.directoryName, isDirectory: true))
    }

    public func templates() -> [CustomTemplate] { templateStore.all() }

    public nonisolated func templateURL(_ id: UUID) -> URL {
        TemplateStore(directory: root.appendingPathComponent(TemplateStore.directoryName, isDirectory: true)).fileURL(id)
    }

    /// - Parameter file: a PDF whose first page is the paper
    public func addTemplate(_ template: CustomTemplate, file: URL) throws { try templateStore.add(template, file: file) }

    public func renameTemplate(_ template: CustomTemplate, to name: String) throws {
        var renamed = template
        renamed.name = name
        try templateStore.save(renamed)
    }

    /// Notebooks that use the template keep their own copy.
    public func deleteTemplate(_ id: UUID) throws { try templateStore.delete(id) }

    /// Creates a notebook whose pages, including later ones, use a custom template.
    public func createNotebook(title: String, folderID: UUID?, template: CustomTemplate, paper: Paper) throws -> NotebookManifest {
        let asset = AssetRecord(fileExtension: "pdf", originalName: template.name, isTemplate: true)
        let background = PageBackground.pdf(assetID: asset.id, pageIndex: 0, rotation: 0)
        var document = NotebookDocument(
            pages: [Page(size: template.size, background: background)], assets: [asset], defaultPaper: paper, defaultPageSize: template.size)
        document.defaultBackground = background
        return try install(NotebookManifest(title: title, folderID: folderID, pageCount: 1)) { package in
            try fileManager.copyItem(at: templateStore.fileURL(template.id), to: package.assetURL(asset))
            try package.writeDocument(document)
        }
    }

    // MARK: Copying pages

    /// Copies pages into another notebook's package without changing its document. The caller inserts
    /// the result into the document and saves it, or passes it to an open editor.
    public func preparePages(_ ids: [UUID], of source: UUID, for target: UUID) throws -> (pages: [Page], assets: [AssetRecord]) {
        let from = try package(source), to = try package(target)
        try to.createDirectories()
        let document = try readNotebook(source).document
        var pages: [Page] = [], used = Set<UUID>()
        for page in document.pages where ids.contains(page.id) {
            let (copy, layers) = page.copyWithFreshIDs()
            try to.copyInk(layers, from: from)
            if let id = page.background.pdfAssetID { used.insert(id) }
            used.formUnion(page.layers.flatMap(\.objects).flatMap(\.assetIDs))
            pages.append(copy)
        }
        let assets = document.assets.filter { used.contains($0.id) }
        try shareAssets(assets, of: source, with: target)
        return (pages, assets)
    }

    /// Gives a notebook files of another one. Assets keep their id, so sharing one twice stores it once.
    public func shareAssets(_ assets: [AssetRecord], of source: UUID, with target: UUID) throws {
        guard source != target else { return }
        let from = try package(source), to = try package(target)
        try to.createDirectories()
        for asset in assets where !fileManager.fileExists(atPath: to.assetURL(asset).path) {
            try link(from.assetURL(asset), to: to.assetURL(asset))
        }
    }

    /// Appends copies of pages to a notebook that no editor has open.
    public func copyPages(_ ids: [UUID], of source: UUID, into target: UUID) throws -> NotebookManifest {
        var document = try readNotebook(target).document
        let prepared = try preparePages(ids, of: source, for: target)
        document.insert(prepared.pages, assets: prepared.assets, at: document.pages.count)
        try createVersion(of: target, reason: .automatic)
        return try save(notebook: target, document: document, ink: [:])
    }

    /// Creates a notebook from copies of pages.
    public func createNotebook(title: String, folderID: UUID?, copying ids: [UUID], of source: UUID) throws -> NotebookManifest {
        let original = try readNotebook(source).document
        let pages = original.pages.filter { ids.contains($0.id) }
        guard let first = pages.first else { throw NoteEngineError.notebookNotFound }
        let showsPDF = pages.contains { page in original.sourcePDFs.contains { $0.id == page.background.pdfAssetID } }
        // Starts with a placeholder page, because a notebook is never empty.
        var manifest = try install(
            NotebookManifest(title: title, kind: showsPDF ? .pdf : .notebook, folderID: folderID, pageCount: 1)
        ) { package in
            try package.writeDocument(NotebookDocument(
                pages: [Page(size: first.size, background: .paper(original.defaultPaper))], defaultPaper: original.defaultPaper,
                defaultPageSize: original.defaultPageSize))
        }
        do {
            var document = try readNotebook(manifest.id).document
            let prepared = try preparePages(ids, of: source, for: manifest.id)
            document.pages = prepared.pages
            document.assets = prepared.assets
            manifest = try save(notebook: manifest.id, document: document, ink: [:])
            return manifest
        } catch {
            try? fileManager.removeItem(at: packageURL(manifest.id))
            throw error
        }
    }

    /// Asset files never change, so copies on the same volume can share their storage.
    private func link(_ source: URL, to destination: URL) throws {
        do { try fileManager.linkItem(at: source, to: destination) } catch { try fileManager.copyItem(at: source, to: destination) }
    }

    // MARK: Clips

    /// Copies a file into a notebook's assets. It takes effect once a saved document lists the record.
    public func addAsset(from source: URL, originalName: String, to id: UUID, isTemplate: Bool = false) throws -> AssetRecord {
        let package = try package(id)
        try package.createDirectories()
        let asset = AssetRecord(
            fileExtension: source.pathExtension.lowercased(), originalName: originalName, isTemplate: isTemplate)
        // Copied under a temporary name, so an interrupted copy never looks like an asset.
        let temporary = package.assetsDirectory.appendingPathComponent(AtomicFile.temporaryPrefix + asset.fileName)
        do {
            try fileManager.copyItem(at: source, to: temporary)
            try fileManager.moveItem(at: temporary, to: package.assetURL(asset))
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
        return asset
    }

    /// Adds a page with a clip to a notebook that no editor has open.
    /// - Parameters:
    ///   - replacesFirstPage: removes the empty page a new notebook starts with
    ///   - clip: receives the id under which the file was stored
    public func insertPage(
        withClip file: URL, size: PageSize, into id: UUID, addsBlankPage: Bool, replacesFirstPage: Bool = false,
        clip: @Sendable (UUID) -> PDFClip
    ) throws -> NotebookManifest {
        let asset = try addAsset(from: file, originalName: file.lastPathComponent, to: id)
        var document = try readNotebook(id).document
        document.insertPage(with: clip(asset.id), asset: asset, size: size, addsBlankPage: addsBlankPage)
        if replacesFirstPage { document.deletePages([document.pages[0].id]) }
        try createVersion(of: id, reason: .automatic)
        return try save(notebook: id, document: document, ink: [:])
    }

    // MARK: Version history

    /// Newest first.
    public func versions(of id: UUID) throws -> [NotebookVersion] { VersionStore(package: try package(id)).all().versions }

    /// Saves the current state on disk as a version. Returns nil when nothing changed since the last one.
    @discardableResult
    public func createVersion(
        of id: UUID, reason: NotebookVersion.Reason, name: String? = nil, now: Date = .documentNow
    ) throws -> NotebookVersion? {
        try VersionStore(package: try package(id)).create(reason, name: name, now: now)
    }

    public func deleteVersion(_ version: UUID, of id: UUID) throws {
        try VersionStore(package: try package(id)).delete([version])
    }

    public func document(of version: NotebookVersion, notebook id: UUID) throws -> NotebookDocument {
        try VersionStore(package: try package(id)).document(of: version)
    }

    public func readInk(of version: NotebookVersion, notebook id: UUID, layer: UUID) throws -> Data? {
        try VersionStore(package: try package(id)).ink(of: version, layer: layer)
    }

    /// Brings a version back. The current state becomes a version first, so this can be undone. An
    /// editor must save and close the notebook before.
    ///
    /// Ink that differs is written under new layer ids. The old files stay valid until the page
    /// structure is replaced, which is a single atomic step.
    @discardableResult
    public func restoreVersion(_ version: NotebookVersion, of id: UUID) throws -> NotebookManifest {
        let package = try package(id)
        let versions = VersionStore(package: package)
        var document = try versions.document(of: version)
        var restored: [UUID: Data] = [:]
        for page in document.pages.indices {
            for layer in document.pages[page].layers.indices {
                let old = document.pages[page].layers[layer].id
                guard !versions.isInkUnchanged(old, in: version) else { continue }
                let fresh = UUID()
                restored[fresh] = try versions.ink(of: version, layer: old) // Throws before anything is changed.
                document.pages[page].layers[layer].id = fresh
                if document.pages[page].activeLayerID == old { document.pages[page].activeLayerID = fresh }
            }
        }
        for asset in document.assets where !fileManager.fileExists(atPath: package.assetURL(asset).path) {
            throw NoteEngineError.unreadable(asset.originalName)
        }
        try versions.create(.beforeRestore, name: nil, now: .documentNow)
        return try save(notebook: id, document: document, ink: restored)
    }

    // MARK: Recently Deleted

    @discardableResult
    public func moveToTrash(_ id: UUID, now: Date = .documentNow) throws -> NotebookManifest {
        try updateManifest(id) { $0.deletedAt = now }
    }

    @discardableResult
    public func restoreFromTrash(_ id: UUID) throws -> NotebookManifest {
        try updateManifest(id) { $0.deletedAt = nil }
    }

    /// Permanently deletes a notebook. Only accepts notebooks that are already in Recently Deleted.
    public func purge(_ id: UUID) throws {
        let package = try package(id)
        guard try readOrRebuildManifest(at: package.url).isDeleted else {
            throw NoteEngineError.fileOperation("the notebook is not in Recently Deleted")
        }
        // Deleting a directory is not atomic, a rename is. Interrupted after the rename, the rest is
        // cleaned up with the staging directory at the next launch.
        let doomed = try makeStagingDirectory().appendingPathComponent(package.url.lastPathComponent)
        try fileManager.moveItem(at: package.url, to: doomed)
        try? fileManager.removeItem(at: doomed.deletingLastPathComponent())
    }

    /// Permanently deletes notebooks whose retention period has passed; returns their ids.
    @discardableResult
    public func purgeExpired(now: Date = Date()) throws -> [UUID] {
        var purged: [UUID] = []
        for url in try packageURLs() {
            guard let manifest = try? NotebookPackage(url: url).readManifest().value,
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let deletedAt = manifest.deletedAt,
                  now.timeIntervalSince(deletedAt) > Self.trashRetention else { continue }
            try purge(id)
            purged.append(id)
        }
        return purged
    }

    // MARK: Single-notebook files

    /// Writes a notebook as one portable `.noteengine` file (a ZIP archive of the package), without
    /// its version history: whoever receives the file should not get deleted content with it.
    public func exportNotebook(_ id: UUID, to destination: URL) throws {
        let package = try package(id)
        try ZipWriter.create(at: destination) { zip in
            for file in try Self.files(in: package.url) where !file.path.hasPrefix(VersionStore.directoryName + "/") {
                try zip.add(file: file.url, path: file.path)
            }
        }
    }

    /// Imports a `.noteengine` file. If the notebook already exists it is added as a second copy.
    public func importNotebook(from source: URL, folderID: UUID?) throws -> NotebookManifest {
        let staged = NotebookPackage(url: try makeStagingDirectory())
        defer { try? fileManager.removeItem(at: staged.url) }
        try ZipReader(url: source).extractAll(to: staged.url)
        try staged.createDirectories()
        var manifest = try Self.validatedManifest(of: staged)
        if fileManager.fileExists(atPath: packageURL(manifest.id).path) { manifest.id = UUID() }
        manifest.folderID = folderID
        manifest.deletedAt = nil
        try staged.writeManifest(manifest)
        try fileManager.moveItem(at: staged.url, to: packageURL(manifest.id))
        return manifest
    }

    // MARK: Backup

    /// Writes everything — notebooks, imported files, folders and settings — into one file.
    public func createBackup(
        at destination: URL, appVersion: String, progress: @Sendable (Double) -> Void = { _ in }
    ) throws -> BackupInfo {
        let files = try Self.files(in: root).filter { !$0.path.hasPrefix(".staging/") }
        let info = BackupInfo(
            createdAt: .documentNow, appVersion: appVersion, notebookCount: try packageURLs().count,
            fileCount: files.count, totalBytes: files.reduce(0) { $0 + $1.size })
        try ZipWriter.create(at: destination) { zip in
            try zip.add(data: DocumentCoding.encode(info), path: BackupInfo.fileName)
            var written: Int64 = 0
            for file in files {
                try zip.add(file: file.url, path: BackupInfo.contentPrefix + file.path)
                written += file.size
                progress(info.totalBytes == 0 ? 1 : Double(written) / Double(info.totalBytes))
            }
        }
        return info
    }

    /// Checks a backup completely — every checksum, every notebook — without changing the workspace.
    public func inspectBackup(at source: URL) throws -> BackupInfo {
        let (staging, info, _) = try stageBackup(source)
        try? fileManager.removeItem(at: staging)
        return info
    }

    /// Restores a backup. Nothing is touched until the whole file has been verified, and no mode
    /// destroys existing notebooks: see `RestoreMode`.
    public func restoreBackup(from source: URL, mode: RestoreMode) throws -> RestoreSummary {
        let (staging, info, packages) = try stageBackup(source)
        defer { try? fileManager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(String(BackupInfo.contentPrefix.dropLast()), isDirectory: true)

        let backupFolders = try (try? Data(contentsOf: staged.appendingPathComponent("library.json"))).map {
            FolderTree(try SchemaMigrator.library.decode(LibraryFile.self, from: $0).folders)
        } ?? FolderTree()

        var summary = RestoreSummary()
        let existing = Dictionary(uniqueKeysWithValues: try packageURLs().compactMap { url -> (UUID, NotebookManifest?)? in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            return (id, try? readOrRebuildManifest(at: url))
        })

        try templateStore.merge(TemplateStore(directory: staged.appendingPathComponent(TemplateStore.directoryName, isDirectory: true)))

        switch mode {
        case .merge:
            var folders = try readFolders()
            for folder in backupFolders.folders { folders.add(folder) }
            try saveFolders(FolderTree(folders.folders))
        case .replace:
            let incoming = Set(packages.map(\.manifest.id))
            for (id, manifest) in existing where manifest != nil {
                if manifest?.isDeleted == false { try moveToTrash(id) }
                if incoming.contains(id) { try rekey(id) }
                summary.movedToTrash += 1
            }
            try saveFolders(backupFolders)
            if let settings = try? DocumentCoding.decode(
                AppSettings.self, from: Data(contentsOf: staged.appendingPathComponent("settings.json"))) {
                try saveSettings(settings)
                summary.settings = settings
            }
        }

        for (package, original) in packages {
            var manifest = original
            if fileManager.fileExists(atPath: packageURL(manifest.id).path) {
                if let current = existing[manifest.id] ?? nil, current.modifiedAt == manifest.modifiedAt {
                    summary.unchanged += 1
                    continue
                }
                manifest.id = UUID()
                manifest.title += " (from backup)"
                summary.addedAsCopy += 1
            } else {
                summary.restored += 1
            }
            try package.writeManifest(manifest)
            try fileManager.moveItem(at: package.url, to: packageURL(manifest.id))
        }
        summary.backupDate = info.createdAt
        return summary
    }

    private func stageBackup(
        _ source: URL
    ) throws -> (staging: URL, info: BackupInfo, packages: [(package: NotebookPackage, manifest: NotebookManifest)]) {
        let zip = try ZipReader(url: source)
        guard let infoData = try zip.data(at: BackupInfo.fileName),
              let info = try? DocumentCoding.decode(BackupInfo.self, from: infoData) else {
            throw NoteEngineError.invalidArchive("this is not a NoteEngine backup.")
        }
        guard info.formatVersion <= BackupInfo.currentFormatVersion else {
            throw NoteEngineError.newerSchema(found: info.formatVersion, supported: BackupInfo.currentFormatVersion)
        }
        let staging = try makeStagingDirectory()
        do {
            try zip.extractAll(to: staging)
            let directory = staging.appendingPathComponent(BackupInfo.contentPrefix + "Notebooks", isDirectory: true)
            let urls = ((try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == NotebookPackage.fileExtension }
            guard urls.count == info.notebookCount else {
                throw NoteEngineError.invalidArchive("some notebooks are missing from the backup.")
            }
            let packages = try urls.map { url in
                let package = NotebookPackage(url: url)
                try package.createDirectories()
                return (package, try Self.validatedManifest(of: package))
            }
            return (staging, info, packages)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    /// Gives an existing notebook a new identity so that another one can take its id.
    private func rekey(_ id: UUID) throws {
        let fresh = UUID()
        try fileManager.moveItem(at: packageURL(id), to: packageURL(fresh))
        try updateManifest(fresh) { _ in }
    }

    private static func validatedManifest(of package: NotebookPackage) throws -> NotebookManifest {
        let manifest = try package.readManifest().value
        let document = try package.readDocument().value
        for asset in document.assets where !FileManager.default.fileExists(atPath: package.assetURL(asset).path) {
            throw NoteEngineError.invalidArchive("“\(manifest.title)” is missing \(asset.originalName).")
        }
        return manifest
    }

    // MARK: Storage

    public func storageUsage() throws -> StorageUsage {
        var usage = StorageUsage()
        for url in try packageURLs() {
            let isDeleted = (try? NotebookPackage(url: url).readManifest().value.isDeleted) ?? false
            for file in try Self.files(in: url) {
                if isDeleted {
                    usage.recentlyDeleted += file.size
                } else if file.path.hasPrefix(VersionStore.directoryName + "/") {
                    // A file with a second hard link is the current ink, which is counted already.
                    if file.linkCount < 2 { usage.versions += file.size }
                } else if file.path.hasPrefix("ink/") {
                    usage.handwriting += file.size
                } else if file.path.hasPrefix("assets/") {
                    usage.importedFiles += file.size
                } else {
                    usage.metadata += file.size
                }
            }
        }
        return usage
    }

    // MARK: Paths

    private nonisolated func packageURL(_ id: UUID) -> URL {
        notebooksDirectory.appendingPathComponent(
            "\(id.uuidString).\(NotebookPackage.fileExtension)", isDirectory: true)
    }

    private func package(_ id: UUID) throws -> NotebookPackage {
        let url = packageURL(id)
        guard fileManager.fileExists(atPath: url.path) else { throw NoteEngineError.notebookNotFound }
        return NotebookPackage(url: url)
    }

    struct FileEntry { let url: URL; let path: String; let size: Int64; let linkCount: Int }

    /// All regular files below `directory` with `/`-separated relative paths, without internal files.
    static func files(in directory: URL) throws -> [FileEntry] {
        guard let enumerator = FileManager.default.enumerator(atPath: directory.path) else { return [] }
        var result: [FileEntry] = []
        while let path = enumerator.nextObject() as? String {
            guard !AtomicFile.isInternal((path as NSString).lastPathComponent) else { continue }
            let url = directory.appendingPathComponent(path)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { continue }
            result.append(FileEntry(
                url: url, path: path, size: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
                linkCount: (attributes[.referenceCount] as? NSNumber)?.intValue ?? 1))
        }
        return result.sorted { $0.path < $1.path }
    }
}
