import XCTest
@testable import NoteEngineCore

final class BackupTests: WorkspaceTestCase {
    private func populate() async throws -> (pdf: NotebookManifest, notes: NotebookManifest, layer: UUID, folder: Folder) {
        let folder = Folder(name: "Elektrik Makineleri")
        try await store.saveFolders(FolderTree([folder]))
        var settings = AppSettings()
        settings.theme = .light
        try await store.saveSettings(settings)
        let pdf = try await makePDFNotebook()
        let notes = try await makeNotebook("Üç Faz", folder: folder.id)
        let layer = try await store.openNotebook(notes.id).document.pages[0].activeLayerID
        let saved = try await store.save(notebook: notes.id, document: nil, ink: [layer: Data("ink v1".utf8)])
        return (pdf, saved, layer, folder)
    }

    /// The reinstall scenario: the sandbox is gone, only the backup file is left.
    func testRestoreIntoEmptyWorkspaceIsComplete() async throws {
        let (pdf, notes, layer, folder) = try await populate()
        let backup = file("all.noteenginebackup")
        let info = try await store.createBackup(at: backup, appVersion: "1.0")
        XCTAssertEqual(info.notebookCount, 2)

        for mode in [RestoreMode.merge, .replace] {
            let fresh = try WorkspaceStore(root: file("Fresh-\(mode)"))
            let summary = try await fresh.restoreBackup(from: backup, mode: mode)
            XCTAssertEqual(summary.restored, 2)
            let library = try await fresh.loadLibrary()
            XCTAssertEqual(Set(library.notebooks), [pdf, notes])
            XCTAssertEqual(library.folders.folders, [folder])
            let ink = try await fresh.readInk(notebook: notes.id, layer: layer)
            XCTAssertEqual(ink, Data("ink v1".utf8))
            let opened = try await fresh.openNotebook(pdf.id)
            XCTAssertEqual(try Data(contentsOf: fresh.assetURL(notebook: pdf.id, asset: opened.document.assets[0])),
                           Data("%PDF-1.4 fake body".utf8))
            XCTAssertEqual(summary.settings?.theme, mode == .replace ? .light : nil)
        }
    }

    func testMergeKeepsBothVersionsOfAChangedNotebook() async throws {
        let (pdf, notes, layer, _) = try await populate()
        let backup = file("b.noteenginebackup")
        _ = try await store.createBackup(at: backup, appVersion: "1.0")
        try await Task.sleep(for: .milliseconds(5))
        try await store.save(notebook: notes.id, document: nil, ink: [layer: Data("ink v2".utf8)])

        let summary = try await store.restoreBackup(from: backup, mode: .merge)
        XCTAssertEqual(summary.unchanged, 1)
        XCTAssertEqual(summary.addedAsCopy, 1)
        let current = try await store.readInk(notebook: notes.id, layer: layer)
        XCTAssertEqual(current, Data("ink v2".utf8), "newer work must survive a merge")
        let library = try await store.loadLibrary()
        XCTAssertEqual(library.notebooks.count, 3)
        let copy = try XCTUnwrap(library.notebooks.first { $0.title == "Üç Faz (from backup)" })
        let old = try await store.readInk(notebook: copy.id, layer: layer)
        XCTAssertEqual(old, Data("ink v1".utf8))
        XCTAssertTrue(library.notebooks.contains { $0.id == pdf.id })
    }

    func testReplaceMovesCurrentWorkToTrash() async throws {
        let (_, notes, layer, _) = try await populate()
        let backup = file("b.noteenginebackup")
        _ = try await store.createBackup(at: backup, appVersion: "1.0")
        try await store.save(notebook: notes.id, document: nil, ink: [layer: Data("ink v2".utf8)])
        let extra = try await makeNotebook("Created later")

        let summary = try await store.restoreBackup(from: backup, mode: .replace)
        XCTAssertEqual(summary.restored, 2)
        XCTAssertEqual(summary.movedToTrash, 3)
        let library = try await store.loadLibrary()
        XCTAssertEqual(library.notebooks.filter { !$0.isDeleted }.count, 2)
        XCTAssertEqual(library.notebooks.first { $0.id == extra.id }?.isDeleted, true)
        let live = try await store.readInk(notebook: notes.id, layer: layer)
        XCTAssertEqual(live, Data("ink v1".utf8))
        let trashed = try XCTUnwrap(library.notebooks.first { $0.title == "Üç Faz" && $0.isDeleted })
        let kept = try await store.readInk(notebook: trashed.id, layer: layer)
        XCTAssertEqual(kept, Data("ink v2".utf8))
    }

    func testDamagedBackupChangesNothing() async throws {
        _ = try await populate()
        let backup = file("b.noteenginebackup")
        _ = try await store.createBackup(at: backup, appVersion: "1.0")
        let good = try Data(contentsOf: backup)
        let before = try snapshot(store.root)
        var variants = [good.prefix(good.count / 2), good.dropLast(1), Data(), Data("not a zip".utf8)].map { Data($0) }
        // Flip one byte inside the stored PDF.
        let marker = try XCTUnwrap(good.range(of: Data("fake body".utf8)))
        var flipped = good
        flipped[marker.lowerBound] ^= 1
        variants.append(flipped)
        for (index, bytes) in variants.enumerated() {
            let damaged = file("damaged-\(index)")
            try bytes.write(to: damaged)
            for mode in [RestoreMode.merge, .replace] {
                await assertThrows { try await self.store.restoreBackup(from: damaged, mode: mode) }
            }
        }
        XCTAssertEqual(try snapshot(store.root), before)
    }

    private func snapshot(_ root: URL) throws -> [String: Data] {
        Dictionary(uniqueKeysWithValues: try WorkspaceStore.files(in: root).map { ($0.path, try Data(contentsOf: $0.url)) })
    }

    func testNotebookFileRoundTrip() async throws {
        let (_, notes, layer, _) = try await populate()
        let exported = file("Three Phase.noteengine")
        try await store.exportNotebook(notes.id, to: exported)
        let second = try await store.importNotebook(from: exported, folderID: nil)
        XCTAssertNotEqual(second.id, notes.id, "importing an existing notebook adds a copy")
        let ink = try await store.readInk(notebook: second.id, layer: layer)
        XCTAssertEqual(ink, Data("ink v1".utf8))
        let other = try WorkspaceStore(root: file("Other"))
        let moved = try await other.importNotebook(from: exported, folderID: nil)
        XCTAssertEqual(moved.id, notes.id)
        XCTAssertNil(moved.folderID)
        await assertThrows { try await self.store.restoreBackup(from: exported, mode: .merge) }
    }

    func testArchiveRejectsUnsafePaths() throws {
        for path in ["../evil", "/etc/passwd", "a/../../b", "a//b", "a\\b", "", "./a"] {
            XCTAssertFalse(ZipReader.isSafe(path), path)
            guard !path.isEmpty else { continue }
            let archive = file("evil-\(UUID().uuidString).zip")
            try ZipWriter.create(at: archive) { try $0.add(data: Data("x".utf8), path: path) }
            XCTAssertThrowsError(try ZipReader(url: archive), path)
        }
        XCTAssertTrue(ZipReader.isSafe("Workspace/Notebooks/x.noteengine/manifest.json"))
    }

    func testArchiveWithManyAndEmptyFiles() throws {
        let archive = file("many.zip")
        try ZipWriter.create(at: archive) { zip in
            for index in 0..<70_000 { try zip.add(data: index % 2 == 0 ? Data() : Data("\(index)".utf8), path: "f/\(index)") }
        }
        let reader = try ZipReader(url: archive) // More than 65 535 entries needs ZIP64.
        XCTAssertEqual(reader.entries.count, 70_000)
        XCTAssertEqual(try reader.data(at: "f/69999"), Data("69999".utf8))
        XCTAssertEqual(try reader.data(at: "f/0"), Data())
    }
}
