import XCTest
@testable import NoteEngineCore

final class FolderAndQueryTests: XCTestCase {
    private func tree() -> (FolderTree, a: UUID, b: UUID, c: UUID, d: UUID) {
        let a = Folder(name: "A"), b = Folder(parentID: a.id, name: "B"), c = Folder(parentID: b.id, name: "C"), d = Folder(name: "D")
        return (FolderTree([a, b, c, d]), a.id, b.id, c.id, d.id)
    }

    func testRowsAndCollapse() {
        var (tree, a, b, c, d) = tree()
        XCTAssertEqual(tree.rows().map(\.id), [a, b, c, d])
        XCTAssertEqual(tree.rows().map(\.depth), [0, 1, 2, 0])
        tree.update(b) { $0.isCollapsed = true }
        XCTAssertEqual(tree.rows().map(\.id), [a, b, d])
        XCTAssertEqual(tree.rows(respectingCollapse: false).count, 4)
    }

    func testMovesRejectCycles() {
        var (tree, a, b, c, d) = tree()
        XCTAssertFalse(tree.move(a, into: c))
        XCTAssertFalse(tree.move(a, into: a))
        XCTAssertFalse(tree.move(a, .before, c))
        XCTAssertFalse(tree.move(a, .before, a))
        XCTAssertTrue(tree.move(d, into: b))
        XCTAssertEqual(tree.children(of: b).map(\.id), [c, d])
        XCTAssertTrue(tree.move(d, .before, c))
        XCTAssertEqual(tree.children(of: b).map(\.id), [d, c])
        XCTAssertTrue(tree.move(c, .after, a))
        XCTAssertEqual(tree.children(of: nil).map(\.id), [a, c])
        tree.update(b) { $0.parentID = c } // Not allowed to bypass `move`.
        XCTAssertEqual(tree[b]?.parentID, a)
    }

    func testRemoveReturnsSubtree() {
        var (tree, a, b, c, d) = tree()
        XCTAssertEqual(tree.remove(a), [a, b, c])
        XCTAssertEqual(tree.folders.map(\.id), [d])
    }

    func testInvalidHierarchiesAreRepaired() {
        let x = UUID(), y = UUID()
        let cyclic = FolderTree([
            Folder(id: x, parentID: y, name: "X"), Folder(id: y, parentID: x, name: "Y"),
            Folder(parentID: UUID(), name: "Orphan"), Folder(id: x, name: "Duplicate"),
        ])
        XCTAssertEqual(cyclic.folders.count, 3)
        XCTAssertEqual(cyclic.rows(respectingCollapse: false).count, 3, "every folder must stay reachable")
    }

    func testQuery() {
        let (tree, a, _, c, d) = tree()
        let now = Date()
        func notebook(_ title: String, _ folder: UUID?, age: TimeInterval, _ change: (inout NotebookManifest) -> Void = { _ in }) -> NotebookManifest {
            var manifest = NotebookManifest(title: title, folderID: folder, createdAt: now.addingTimeInterval(-age), pageCount: 1)
            change(&manifest)
            return manifest
        }
        let day = 86_400.0
        let all = [
            notebook("Ders 10", c, age: day), notebook("Ders 2", a, age: 20 * day) { $0.isFavorite = true },
            notebook("Çözümler", d, age: 2 * day) { $0.kind = .pdf }, notebook("Old", a, age: day) { $0.isArchived = true },
            notebook("Gone", a, age: day) { $0.deletedAt = now }, notebook("GoneArchived", a, age: day) { $0.deletedAt = now; $0.isArchived = true },
        ]
        func titles(_ query: LibraryQuery, matches: Set<UUID> = []) -> [String] {
            query.run(on: all, folders: tree, contentMatches: matches, now: now).map(\.title)
        }
        XCTAssertEqual(titles(LibraryQuery()), ["Ders 10", "Çözümler", "Ders 2"])
        XCTAssertEqual(titles(LibraryQuery(sort: .name, ascending: true)), ["Çözümler", "Ders 2", "Ders 10"])
        XCTAssertEqual(titles(LibraryQuery(scope: .folder(a))), ["Ders 10", "Ders 2"], "includes subfolders")
        XCTAssertEqual(titles(LibraryQuery(scope: .pdfs)), ["Çözümler"])
        XCTAssertEqual(titles(LibraryQuery(scope: .archived)), ["Old"])
        XCTAssertEqual(Set(titles(LibraryQuery(scope: .recentlyDeleted))), ["Gone", "GoneArchived"])
        XCTAssertEqual(titles(LibraryQuery(filter: .recent)), ["Ders 10", "Çözümler"])
        XCTAssertEqual(titles(LibraryQuery(filter: .favorites)), ["Ders 2"])
        XCTAssertEqual(titles(LibraryQuery(searchText: "cozum")), ["Çözümler"])
        XCTAssertEqual(titles(LibraryQuery(searchText: "ders c")), ["Ders 10"], "matches title and folder name")
        XCTAssertEqual(titles(LibraryQuery(searchText: "bernoulli"), matches: [all[2].id, all[4].id]), ["Çözümler"])
    }
}
