import Foundation

/// `library.json`: the folder hierarchy. A notebook's folder is recorded in its own manifest, so
/// losing this file costs folder names, never notebooks.
struct LibraryFile: Codable, Sendable {
    static let currentSchemaVersion = 1
    var schemaVersion = LibraryFile.currentSchemaVersion
    var folders: [Folder]
}

public struct DamagedNotebook: Identifiable, Hashable, Sendable {
    public let url: URL
    public let reason: String
    public var id: URL { url }
}

public struct LibrarySnapshot: Sendable {
    public var folders: FolderTree
    public var notebooks: [NotebookManifest]
    /// Packages that could not be read. They are reported and left untouched on disk.
    public var damaged: [DamagedNotebook]
}

public struct OpenedNotebook: Sendable {
    public let manifest: NotebookManifest
    public let document: NotebookDocument
    /// True when the current file was damaged and the previous version was used.
    public let wasRecovered: Bool

    /// For showing a state that is not on disk as a notebook, such as an older version.
    public init(manifest: NotebookManifest, document: NotebookDocument, wasRecovered: Bool = false) {
        self.manifest = manifest
        self.document = document
        self.wasRecovered = wasRecovered
    }
}

public struct StorageUsage: Hashable, Sendable {
    public var handwriting: Int64 = 0
    public var importedFiles: Int64 = 0
    public var metadata: Int64 = 0
    /// Older versions, without the files they share with the current state.
    public var versions: Int64 = 0
    /// Everything in Recently Deleted, not counted in the other categories.
    public var recentlyDeleted: Int64 = 0
    public var total: Int64 { handwriting + importedFiles + metadata + versions + recentlyDeleted }
}
