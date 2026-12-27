import Foundation
import SwiftData

/// Data that can always be rebuilt from the documents, or lost without harm: the text of PDF pages
/// for library search, and where the user left off in each notebook. Documents never live here.
@Model
final class IndexedPage {
    var notebookID: UUID
    var pageIndex: Int
    var text: String

    init(notebookID: UUID, pageIndex: Int, text: String) {
        self.notebookID = notebookID
        self.pageIndex = pageIndex
        self.text = text
    }
}

@Model
final class ReadingPosition {
    @Attribute(.unique) var notebookID: UUID
    var pageIndex: Int
    var openedAt: Date

    init(notebookID: UUID, pageIndex: Int, openedAt: Date) {
        self.notebookID = notebookID
        self.pageIndex = pageIndex
        self.openedAt = openedAt
    }
}

@ModelActor
actor LocalIndex: LocalIndexing {
    /// Opens the index. A damaged or incompatible store is deleted and starts empty.
    static func open(at url: URL) throws -> LocalIndex {
        let schema = Schema([IndexedPage.self, ReadingPosition.self])
        let configuration = ModelConfiguration(schema: schema, url: url)
        if let container = try? ModelContainer(for: schema, configurations: [configuration]) {
            return LocalIndex(modelContainer: container)
        }
        Log.search.error("Local index could not be opened; rebuilding it")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
        return LocalIndex(modelContainer: try ModelContainer(for: schema, configurations: [configuration]))
    }

    func indexedNotebooks() throws -> Set<UUID> {
        // A row with an empty text marks PDFs without extractable text, so they count as indexed.
        let descriptor = FetchDescriptor<IndexedPage>(predicate: #Predicate { $0.pageIndex == 0 })
        return Set(try modelContext.fetch(descriptor).map(\.notebookID))
    }

    func setText(_ pages: [String], for notebookID: UUID) throws {
        try deleteText(of: notebookID)
        for (index, text) in pages.enumerated() where index == 0 || !text.isEmpty {
            modelContext.insert(IndexedPage(notebookID: notebookID, pageIndex: index, text: text))
        }
        try modelContext.save()
    }

    func remove(_ notebookID: UUID) throws {
        try deleteText(of: notebookID)
        try modelContext.delete(model: ReadingPosition.self, where: #Predicate { $0.notebookID == notebookID })
        try modelContext.save()
    }

    private func deleteText(of notebookID: UUID) throws {
        try modelContext.delete(model: IndexedPage.self, where: #Predicate { $0.notebookID == notebookID })
    }

    /// Notebooks with a page containing every term, mapped to the first such page.
    func search(_ terms: [String]) throws -> [UUID: Int] {
        guard let first = terms.first else { return [:] }
        let descriptor = FetchDescriptor<IndexedPage>(
            predicate: #Predicate { $0.text.localizedStandardContains(first) },
            sortBy: [SortDescriptor(\.pageIndex)])
        var result: [UUID: Int] = [:]
        for page in try modelContext.fetch(descriptor) where result[page.notebookID] == nil {
            if terms.dropFirst().allSatisfy({ page.text.localizedStandardContains($0) }) {
                result[page.notebookID] = page.pageIndex
            }
        }
        return result
    }

    func position(of notebookID: UUID) throws -> Int? {
        try fetchPosition(notebookID)?.pageIndex
    }

    func setPosition(_ pageIndex: Int, of notebookID: UUID) throws {
        if let existing = try fetchPosition(notebookID) {
            existing.pageIndex = pageIndex
            existing.openedAt = Date()
        } else {
            modelContext.insert(ReadingPosition(notebookID: notebookID, pageIndex: pageIndex, openedAt: Date()))
        }
        try modelContext.save()
    }

    func recentlyOpened(limit: Int) throws -> [UUID] {
        var descriptor = FetchDescriptor<ReadingPosition>(sortBy: [SortDescriptor(\.openedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor).map(\.notebookID)
    }

    private func fetchPosition(_ notebookID: UUID) throws -> ReadingPosition? {
        var descriptor = FetchDescriptor<ReadingPosition>(predicate: #Predicate { $0.notebookID == notebookID })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }
}
