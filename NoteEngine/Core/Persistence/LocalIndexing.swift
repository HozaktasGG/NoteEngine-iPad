import Foundation

protocol LocalIndexing: Actor {
    func indexedNotebooks() throws -> Set<UUID>
    func setText(_ pages: [String], for notebookID: UUID) throws
    func remove(_ notebookID: UUID) throws
    func search(_ terms: [String]) throws -> [UUID: Int]
    func position(of notebookID: UUID) throws -> Int?
    func setPosition(_ pageIndex: Int, of notebookID: UUID) throws
    func recentlyOpened(limit: Int) throws -> [UUID]
}

/// Used when the on-disk index cannot be created. Search then covers titles only until relaunch.
actor EmptyIndex: LocalIndexing {
    func indexedNotebooks() -> Set<UUID> { [] }
    func setText(_ pages: [String], for notebookID: UUID) {}
    func remove(_ notebookID: UUID) {}
    func search(_ terms: [String]) -> [UUID: Int] { [:] }
    func position(of notebookID: UUID) -> Int? { nil }
    func setPosition(_ pageIndex: Int, of notebookID: UUID) {}
    func recentlyOpened(limit: Int) -> [UUID] { [] }
}
