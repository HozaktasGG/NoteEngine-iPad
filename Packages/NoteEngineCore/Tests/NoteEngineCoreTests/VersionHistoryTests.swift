import XCTest
@testable import NoteEngineCore

final class VersionHistoryTests: WorkspaceTestCase {
    private func versionFiles(_ id: UUID) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: package(id).url.appendingPathComponent("versions/ink").path)) ?? []).sorted()
    }

    func testRestoreBringsBackPagesAndInkAndCanBeUndone() async throws {
        let id = try await makePDFNotebook().id
        let before = try await store.openNotebook(id).document
        let first = before.pages[0].activeLayerID, second = before.pages[1].activeLayerID
        try await store.save(notebook: id, document: nil, ink: [first: Data("old".utf8), second: Data("same".utf8)])
        let created = try await store.createVersion(of: id, reason: .automatic)
        let version = try XCTUnwrap(created)

        // Overwrite ink, delete a page and reopen, which removes the ink file of the deleted page.
        var changed = before
        changed.deletePages([before.pages[1].id])
        try await store.save(notebook: id, document: changed, ink: [first: Data("new".utf8)])
        _ = try await store.openNotebook(id)

        let manifest = try await store.restoreVersion(version, of: id)
        XCTAssertEqual(manifest.pageCount, 2)
        let restored = try await store.openNotebook(id).document
        XCTAssertEqual(restored.pages.map(\.id), before.pages.map(\.id))
        XCTAssertNotEqual(restored.pages[0].activeLayerID, first, "Changed ink must not overwrite the current file")
        let ink = try await [
            store.readInk(notebook: id, layer: restored.pages[0].activeLayerID),
            store.readInk(notebook: id, layer: restored.pages[1].activeLayerID),
        ]
        XCTAssertEqual(ink, [Data("old".utf8), Data("same".utf8)])

        let history = try await store.versions(of: id)
        XCTAssertEqual(history.map(\.reason), [.beforeRestore, .automatic])
        try await store.restoreVersion(history[0], of: id)
        let undone = try await store.openNotebook(id).document
        XCTAssertEqual(undone.pages.count, 1)
        let undoneInk = try await store.readInk(notebook: id, layer: undone.pages[0].activeLayerID)
        XCTAssertEqual(undoneInk, Data("new".utf8))
    }

    func testUnchangedNotebookCreatesNoAutomaticVersion() async throws {
        let id = try await makeNotebook().id
        let first = try await store.createVersion(of: id, reason: .automatic)
        XCTAssertNotNil(first)
        let second = try await store.createVersion(of: id, reason: .automatic)
        XCTAssertNil(second)
        let named = try await store.createVersion(of: id, reason: .manual, name: "Before the exam")
        XCTAssertEqual(named?.name, "Before the exam")
    }

    func testVersionsShareInkFiles() async throws {
        let id = try await makePDFNotebook().id
        let pages = try await store.openNotebook(id).document.pages
        let layers = pages.map(\.activeLayerID)
        try await store.save(notebook: id, document: nil, ink: [layers[0]: Data("a".utf8), layers[1]: Data("b".utf8)])
        try await store.createVersion(of: id, reason: .automatic)
        XCTAssertEqual(versionFiles(id).count, 2)
        var usage = try await store.storageUsage()
        XCTAssertEqual(usage.versions, try size(of: id, "json"), "Linked ink takes no additional space")

        try await store.save(notebook: id, document: nil, ink: [layers[0]: Data("c".utf8)])
        try await store.createVersion(of: id, reason: .automatic)
        XCTAssertEqual(versionFiles(id).count, 3)
        usage = try await store.storageUsage()
        XCTAssertEqual(usage.versions, try size(of: id, "json") + Int64(InkFile.headerSize + 1))

        // Deleting the first version removes only the file nobody else uses.
        let history = try await store.versions(of: id)
        try await store.deleteVersion(history[1].id, of: id)
        XCTAssertEqual(versionFiles(id).count, 2)
        let kept = try await store.readInk(of: history[0], notebook: id, layer: layers[1])
        XCTAssertEqual(kept, Data("b".utf8))
    }

    private func size(of id: UUID, _ fileExtension: String) throws -> Int64 {
        try WorkspaceStore.files(in: package(id).url.appendingPathComponent("versions"))
            .filter { $0.path.hasSuffix(fileExtension) }.reduce(0) { $0 + $1.size }
    }

    func testDamagedVersionChangesNothing() async throws {
        let id = try await makeNotebook().id
        let document = try await store.openNotebook(id).document
        let layer = document.pages[0].activeLayerID
        try await store.save(notebook: id, document: nil, ink: [layer: Data("old".utf8)])
        let created = try await store.createVersion(of: id, reason: .automatic)
        let version = try XCTUnwrap(created)
        try await store.save(notebook: id, document: nil, ink: [layer: Data("new".utf8)])
        let file = package(id).url.appendingPathComponent("versions/ink/\(versionFiles(id)[0])")
        try Data("garbage".utf8).write(to: file)
        await assertThrows(.damagedDrawing) { try await self.store.restoreVersion(version, of: id) }
        let after = try await store.openNotebook(id).document
        XCTAssertEqual(after, document)
        let ink = try await store.readInk(notebook: id, layer: layer)
        XCTAssertEqual(ink, Data("new".utf8))
    }

    func testBackupKeepsHistoryButSharedFileDoesNot() async throws {
        let id = try await makeNotebook().id
        let layer = try await store.openNotebook(id).document.pages[0].activeLayerID
        try await store.save(notebook: id, document: nil, ink: [layer: Data("secret".utf8)])
        try await store.createVersion(of: id, reason: .automatic)
        try await store.save(notebook: id, document: nil, ink: [layer: Data("public".utf8)])

        try await store.exportNotebook(id, to: file("shared.noteengine"))
        XCTAssertNil(try Data(contentsOf: file("shared.noteengine")).range(of: Data("secret".utf8)))

        _ = try await store.createBackup(at: file("all.noteenginebackup"), appVersion: "1")
        let other = try WorkspaceStore(root: file("Other"))
        _ = try await other.restoreBackup(from: file("all.noteenginebackup"), mode: .merge)
        let versions = try await other.versions(of: id)
        XCTAssertEqual(versions.count, 1)
        try await other.restoreVersion(versions[0], of: id)
        let restored = try await other.openNotebook(id).document.pages[0].activeLayerID
        let ink = try await other.readInk(notebook: id, layer: restored)
        XCTAssertEqual(ink, Data("secret".utf8))
    }

    func testRetentionThinsOutOldAutomaticVersions() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func version(hoursAgo: Double, _ reason: NotebookVersion.Reason = .automatic) -> NotebookVersion {
            NotebookVersion(
                id: UUID(), createdAt: now.addingTimeInterval(-hoursAgo * 3600), reason: reason, name: nil, pageCount: 1, ink: [:])
        }
        let hourly = (0..<24).map { version(hoursAgo: Double($0)) }
        XCTAssertTrue(NotebookVersion.expired(hourly, now: now).isEmpty)

        let month = (24..<(24 * 30)).map { version(hoursAgo: Double($0)) }
        let keptOfMonth = month.count - NotebookVersion.expired(month, now: now).count
        XCTAssertTrue((29...30).contains(keptOfMonth), "\(keptOfMonth)")

        let year = (31..<365).map { version(hoursAgo: Double($0) * 24) }
        let keptOfYear = year.count - NotebookVersion.expired(year, now: now).count
        XCTAssertTrue((47...50).contains(keptOfYear), "\(keptOfYear)")

        let old = [version(hoursAgo: 24 * 500), version(hoursAgo: 24 * 500, .manual)]
        XCTAssertEqual(NotebookVersion.expired(old, now: now).map(\.id), [old[0].id])
        // Running it again must not remove more.
        let expired = Set(NotebookVersion.expired(year, now: now).map(\.id))
        XCTAssertTrue(NotebookVersion.expired(year.filter { !expired.contains($0.id) }, now: now).isEmpty)
    }
}
