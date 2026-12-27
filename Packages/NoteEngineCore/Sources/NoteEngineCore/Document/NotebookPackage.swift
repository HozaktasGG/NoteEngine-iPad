import Foundation

/// File access for one `.noteengine` directory. Stateless and synchronous; `WorkspaceStore`
/// serializes access to it.
///
///     <id>.noteengine/
///       manifest.json       title, folder, dates — all the library needs
///       document.json       pages, layers, objects, assets
///       ink/<layerID>.ink   one checksummed drawing per layer
///       assets/<id>.<ext>   imported files, never modified
struct NotebookPackage: Sendable {
    static let fileExtension = "noteengine"

    let url: URL

    var manifestURL: URL { url.appendingPathComponent("manifest.json") }
    var documentURL: URL { url.appendingPathComponent("document.json") }
    var inkDirectory: URL { url.appendingPathComponent("ink", isDirectory: true) }
    var assetsDirectory: URL { url.appendingPathComponent("assets", isDirectory: true) }

    func inkURL(_ layerID: UUID) -> URL { inkDirectory.appendingPathComponent("\(layerID.uuidString).ink") }
    func assetURL(_ asset: AssetRecord) -> URL { assetsDirectory.appendingPathComponent(asset.fileName) }

    func createDirectories() throws {
        for directory in [inkDirectory, assetsDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: Metadata

    func readManifest() throws -> (value: NotebookManifest, recovered: Bool) {
        try AtomicFile.readRecovering(manifestURL) { try SchemaMigrator.manifest.decode(NotebookManifest.self, from: $0) }
    }

    func writeManifest(_ manifest: NotebookManifest) throws {
        try AtomicFile.write(DocumentCoding.encode(manifest), to: manifestURL, keepPrevious: true)
    }

    func readDocument() throws -> (value: NotebookDocument, recovered: Bool) {
        try AtomicFile.readRecovering(documentURL) { data in
            let document = try SchemaMigrator.document.decode(NotebookDocument.self, from: data)
            try Self.validate(document)
            return document
        }
    }

    func writeDocument(_ document: NotebookDocument) throws {
        try AtomicFile.write(DocumentCoding.encode(document), to: documentURL, keepPrevious: true)
    }

    /// Rejects documents that decode but would break the editor or escape the package directory.
    static func validate(_ document: NotebookDocument) throws {
        let assetIDs = Set(document.assets.map(\.id))
        let allLayers = document.pages.flatMap { $0.layers.map(\.id) }
        let isValid = !document.pages.isEmpty
            && Set(document.pages.map(\.id)).count == document.pages.count
            && Set(allLayers).count == allLayers.count
            && document.pages.allSatisfy { page in
                page.size.isValid && !page.layers.isEmpty
                    && (page.background.pdfAssetID.map(assetIDs.contains) ?? true)
            }
            && document.assets.allSatisfy { $0.fileName == ($0.fileName as NSString).lastPathComponent && !$0.fileName.hasPrefix(".") }
        guard isValid else { throw NoteEngineError.unreadable("document.json") }
    }

    // MARK: Ink

    /// Nil means the layer has never been drawn on.
    func readInk(_ layerID: UUID) throws -> Data? {
        let file = inkURL(layerID)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try InkFile.unwrap(Data(contentsOf: file))
    }

    func writeInk(_ payload: Data, for layerID: UUID) throws {
        try AtomicFile.write(InkFile.wrap(payload), to: inkURL(layerID))
    }

    func copyInk(_ copies: [LayerCopy], from source: NotebookPackage) throws {
        for pair in copies {
            let from = source.inkURL(pair.source)
            guard FileManager.default.fileExists(atPath: from.path) else { continue }
            try FileManager.default.copyItem(at: from, to: inkURL(pair.copy))
        }
    }

    // MARK: Maintenance

    /// Deletes ink of pages that are gone and leftovers of interrupted writes. Page deletion only
    /// edits `document.json`, which is what makes it undoable; the files go away here, the next time
    /// the notebook is opened.
    func removeOrphans(keeping document: NotebookDocument) {
        let fileManager = FileManager.default
        let keep = Set(document.layerIDs.map { "\($0.uuidString).ink" })
        for name in (try? fileManager.contentsOfDirectory(atPath: inkDirectory.path)) ?? [] where !keep.contains(name) {
            try? fileManager.removeItem(at: inkDirectory.appendingPathComponent(name))
        }
        for name in (try? fileManager.contentsOfDirectory(atPath: url.path)) ?? []
        where name.hasPrefix(AtomicFile.temporaryPrefix) {
            try? fileManager.removeItem(at: url.appendingPathComponent(name))
        }
    }
}
