import Foundation

public enum LibraryScope: Hashable, Sendable {
    case all
    case folder(UUID)
    case pdfs
    case favorites
    case archived
    case recentlyDeleted
}

public enum LibraryFilter: String, CaseIterable, Sendable {
    case all, recent, favorites
    public var displayName: String { rawValue.capitalized }
}

public enum LibrarySort: String, CaseIterable, Sendable {
    case modified, created, name
    public var displayName: String {
        switch self {
        case .modified: "Date modified"
        case .created: "Date created"
        case .name: "Name"
        }
    }
}

/// What the notebook browser shows. A pure function of its inputs.
public struct LibraryQuery: Hashable, Sendable {
    public var scope: LibraryScope
    public var filter: LibraryFilter
    public var sort: LibrarySort
    public var ascending: Bool
    public var searchText: String

    /// "Recent" means modified within this period.
    public static let recentPeriod: TimeInterval = 7 * 24 * 60 * 60

    public init(
        scope: LibraryScope = .all, filter: LibraryFilter = .all, sort: LibrarySort = .modified,
        ascending: Bool = false, searchText: String = ""
    ) {
        self.scope = scope
        self.filter = filter
        self.sort = sort
        self.ascending = ascending
        self.searchText = searchText
    }

    /// - Parameter contentMatches: notebooks whose indexed text matches `searchText`.
    public func run(
        on notebooks: [NotebookManifest], folders: FolderTree, contentMatches: Set<UUID> = [], now: Date = Date()
    ) -> [NotebookManifest] {
        let subtree: Set<UUID> = if case .folder(let id) = scope { folders.subtree(of: id) } else { [] }
        let terms = searchText.split(whereSeparator: \.isWhitespace).map(String.init)

        return notebooks.filter { notebook in
            guard notebook.isDeleted == (scope == .recentlyDeleted) else { return false }
            guard notebook.isDeleted || notebook.isArchived == (scope == .archived) else { return false }
            switch scope {
            case .all, .archived, .recentlyDeleted: break
            case .folder: guard let folder = notebook.folderID, subtree.contains(folder) else { return false }
            case .pdfs: guard notebook.kind == .pdf else { return false }
            case .favorites: guard notebook.isFavorite else { return false }
            }
            switch filter {
            case .all: break
            case .recent: guard now.timeIntervalSince(notebook.modifiedAt) <= Self.recentPeriod else { return false }
            case .favorites: guard notebook.isFavorite else { return false }
            }
            guard !terms.isEmpty, !contentMatches.contains(notebook.id) else { return true }
            let folderName = notebook.folderID.flatMap { folders[$0]?.name } ?? ""
            let haystack = ([notebook.title, folderName] + notebook.tags).joined(separator: " ")
            return terms.allSatisfy {
                haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
        .sorted { first, second in
            let isBefore: Bool
            switch sort {
            case .name:
                let order = first.title.localizedStandardCompare(second.title)
                if order == .orderedSame { return first.id.uuidString < second.id.uuidString }
                isBefore = order == .orderedAscending
            case .created, .modified:
                let a = sort == .created ? first.createdAt : first.modifiedAt
                let b = sort == .created ? second.createdAt : second.modifiedAt
                if a == b { return first.id.uuidString < second.id.uuidString }
                isBefore = a < b
            }
            return ascending ? isBefore : !isBefore
        }
    }
}
