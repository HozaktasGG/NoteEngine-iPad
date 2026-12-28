import Foundation

public enum NotebookKind: String, Hashable, Sendable, Codable {
    case notebook
    case pdf
}

/// The small, frequently read half of a notebook package: everything the library needs to list
/// a notebook without opening it.
public struct NotebookManifest: Identifiable, Hashable, Sendable, Codable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var title: String
    public var kind: NotebookKind
    public var folderID: UUID?
    public var isFavorite: Bool
    public var isArchived: Bool
    /// Non-nil while the notebook is in Recently Deleted.
    public var deletedAt: Date?
    public var createdAt: Date
    public var modifiedAt: Date
    /// A cached count for the library; `document.json` is authoritative.
    public var pageCount: Int
    public var tags: [String]

    public init(
        id: UUID = UUID(), title: String, kind: NotebookKind = .notebook, folderID: UUID? = nil,
        createdAt: Date = .documentNow, pageCount: Int
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.title = title
        self.kind = kind
        self.folderID = folderID
        self.isFavorite = false
        self.isArchived = false
        self.deletedAt = nil
        self.createdAt = createdAt
        self.modifiedAt = createdAt
        self.pageCount = pageCount
        self.tags = []
    }

    public var isDeleted: Bool { deletedAt != nil }
}

/// A binary file stored in the package's `assets` directory.
public struct AssetRecord: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    /// File name inside `assets/`, always `<id>.<extension>`.
    public var fileName: String
    /// The name the file had when it was imported.
    public var originalName: String
    /// True for paper templates: a PDF, but not one the notebook is about.
    public var isTemplate: Bool?

    public init(id: UUID = UUID(), fileExtension: String, originalName: String, isTemplate: Bool = false) {
        self.id = id
        self.fileName = "\(id.uuidString).\(fileExtension)"
        self.originalName = originalName
        self.isTemplate = isTemplate ? true : nil
    }
}
