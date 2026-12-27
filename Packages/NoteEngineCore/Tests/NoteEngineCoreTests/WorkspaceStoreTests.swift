import XCTest
@testable import NoteEngineCore

final class WorkspaceStoreTests: WorkspaceTestCase {
    func testCreateSaveReopen() async throws {
        let notebook = try await makeNotebook("Three Phase")
        var opened = try await store.openNotebook(notebook.id)
        XCTAssertEqual(opened.document.pages.count, 1)
        XCTAssertFalse(opened.wasRecovered)

        var document = opened.document
        let page = document.insertBlankPage(at: 1)
        let ink = Data("strokes".utf8)
        try await store.save(notebook: notebook.id, document: document, ink: [page.activeLayerID: ink])

        // A new store is what the app creates after a relaunch.
        let relaunched = try WorkspaceStore(root: store.root)
        opened = try await relaunched.openNotebook(notebook.id)
        XCTAssertEqual(opened.document, document)
        XCTAssertEqual(opened.manifest.pageCount, 2)
        XCTAssertGreaterThanOrEqual(opened.manifest.modifiedAt, notebook.modifiedAt)
        let restored = try await relaunched.readInk(notebook: notebook.id, layer: page.activeLayerID)
        XCTAssertEqual(restored, ink)
        let blank = try await relaunched.readInk(notebook: notebook.id, layer: document.pages[0].activeLayerID)
        XCTAssertNil(blank)
    }

    func testImportPDFKeepsOriginalBytes() async throws {
        let notebook = try await makePDFNotebook()
        let opened = try await store.openNotebook(notebook.id)
        XCTAssertEqual(notebook.kind, .pdf)
        XCTAssertEqual(opened.document.pages.map(\.size), [.a4, .a4.swapped])
        let asset = try XCTUnwrap(opened.document.assets.first)
        XCTAssertEqual(asset.originalName, "lecture.pdf")
        XCTAssertEqual(try Data(contentsOf: store.assetURL(notebook: notebook.id, asset: asset)), Data("%PDF-1.4 fake body".utf8))
        await assertThrows(.invalidPDF) {
            try await self.store.importPDF(from: self.file("lecture.pdf"), title: "", folderID: nil, pageSizes: [], defaultPaper: Paper())
        }
    }

    func testFailedImportLeavesNothingBehind() async throws {
        await assertThrows {
            try await self.store.importPDF(
                from: self.file("missing.pdf"), title: "X", folderID: nil, pageSizes: [.a4], defaultPaper: Paper())
        }
        let library = try await store.loadLibrary()
        XCTAssertTrue(library.notebooks.isEmpty)
        XCTAssertTrue(library.damaged.isEmpty)
    }

    func testDuplicateIsIndependent() async throws {
        let original = try await makePDFNotebook()
        let layer = try await store.openNotebook(original.id).document.pages[0].activeLayerID
        try await store.save(notebook: original.id, document: nil, ink: [layer: Data("one".utf8)])
        let copy = try await store.duplicateNotebook(original.id)
        XCTAssertEqual(copy.title, "Lecture copy")
        let copied = try await store.openNotebook(copy.id)
        let copiedLayer = copied.document.pages[0].activeLayerID
        XCTAssertNotEqual(copiedLayer, layer)
        try await store.save(notebook: copy.id, document: nil, ink: [copiedLayer: Data("two".utf8)])
        let first = try await store.readInk(notebook: original.id, layer: layer)
        let second = try await store.readInk(notebook: copy.id, layer: copiedLayer)
        XCTAssertEqual(first, Data("one".utf8))
        XCTAssertEqual(second, Data("two".utf8))
        let asset = try XCTUnwrap(copied.document.assets.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.assetURL(notebook: copy.id, asset: asset).path))
    }

    /// Export and thumbnails read a notebook whose editor may still undo a page deletion.
    func testReadingKeepsInkOfDeletedPagesUntilNextOpen() async throws {
        let notebook = try await makeNotebook()
        var document = try await store.openNotebook(notebook.id).document
        let page = document.insertBlankPage(at: 1)
        try await store.save(notebook: notebook.id, document: document, ink: [page.activeLayerID: Data("ink".utf8)])
        document.deletePages([page.id])
        try await store.save(notebook: notebook.id, document: document, ink: [:])
        _ = try await store.readNotebook(notebook.id)
        let kept = try await store.readInk(notebook: notebook.id, layer: page.activeLayerID)
        XCTAssertEqual(kept, Data("ink".utf8))
        _ = try await store.openNotebook(notebook.id)
        let collected = try await store.readInk(notebook: notebook.id, layer: page.activeLayerID)
        XCTAssertNil(collected)
    }

    func testTrashLifecycle() async throws {
        let kept = try await makeNotebook("Kept"), old = try await makeNotebook("Old"), fresh = try await makeNotebook("Fresh")
        await assertThrows { try await self.store.purge(kept.id) }
        let now = Date.documentNow
        try await store.moveToTrash(old.id, now: now.addingTimeInterval(-31 * 86_400))
        try await store.moveToTrash(fresh.id, now: now.addingTimeInterval(-29 * 86_400))
        let purged = try await store.purgeExpired(now: now)
        XCTAssertEqual(purged, [old.id])
        let restored = try await store.restoreFromTrash(fresh.id)
        XCTAssertFalse(restored.isDeleted)
        let library = try await store.loadLibrary()
        XCTAssertEqual(Set(library.notebooks.map(\.id)), [kept.id, fresh.id])
    }

    func testFoldersAndSettingsPersist() async throws {
        var tree = FolderTree()
        tree.add(Folder(name: "Fluid Mechanics"))
        try await store.saveFolders(tree)
        var settings = AppSettings()
        settings.theme = .light
        try await store.saveSettings(settings)
        let relaunched = try WorkspaceStore(root: store.root)
        let library = try await relaunched.loadLibrary()
        let loaded = await relaunched.loadSettings()
        XCTAssertEqual(library.folders, tree)
        XCTAssertEqual(loaded, settings)
    }

    // MARK: Damage and recovery

    func testTruncatedDocumentFallsBackToPreviousVersionAndKeepsInk() async throws {
        let notebook = try await makeNotebook()
        let first = try await store.openNotebook(notebook.id).document
        var second = first
        let page = second.insertBlankPage(at: 1)
        try await store.save(notebook: notebook.id, document: second, ink: [page.activeLayerID: Data("ink".utf8)])
        let package = package(notebook.id)
        let bytes = try Data(contentsOf: package.documentURL)
        try bytes.prefix(bytes.count / 2).write(to: package.documentURL)

        let opened = try await store.openNotebook(notebook.id)
        XCTAssertTrue(opened.wasRecovered)
        XCTAssertEqual(opened.document, first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.inkURL(page.activeLayerID).path),
                      "ink of the lost page must not be collected after a recovery")
    }

    func testLostManifestIsRebuilt() async throws {
        let notebook = try await makePDFNotebook()
        let package = package(notebook.id)
        try Data("garbage".utf8).write(to: package.manifestURL)
        try? FileManager.default.removeItem(at: AtomicFile.previousURL(of: package.manifestURL))
        let library = try await store.loadLibrary()
        XCTAssertEqual(library.notebooks.map(\.title), ["Recovered notebook"])
        XCTAssertEqual(library.notebooks.first?.id, notebook.id)
        XCTAssertEqual(library.notebooks.first?.kind, .pdf)
        XCTAssertEqual(library.notebooks.first?.pageCount, 2)
    }

    func testUnreadableNotebookIsReportedAndLeftInPlace() async throws {
        let good = try await makeNotebook("Good"), bad = try await makeNotebook("Bad")
        let package = package(bad.id)
        for url in [package.manifestURL, package.documentURL] {
            try Data().write(to: url)
            try? FileManager.default.removeItem(at: AtomicFile.previousURL(of: url))
        }
        let library = try await store.loadLibrary()
        XCTAssertEqual(library.notebooks.map(\.id), [good.id])
        XCTAssertEqual(library.damaged.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.url.path))
    }

    func testNewerDocumentIsRefusedInsteadOfFallingBack() async throws {
        let notebook = try await makeNotebook()
        let package = package(notebook.id)
        let document = try await store.openNotebook(notebook.id).document
        try await store.save(notebook: notebook.id, document: document, ink: [:]) // Creates document.json.prev.
        let newer = Data(#"{"schemaVersion":99,"pages":[]}"#.utf8)
        try newer.write(to: package.documentURL)
        await assertThrows(.newerSchema(found: 99, supported: 1)) { try await self.store.openNotebook(notebook.id) }
        XCTAssertEqual(try Data(contentsOf: package.documentURL), newer)
    }

    func testNewerLibraryFileIsNeverOverwritten() async throws {
        try Data(#"{"schemaVersion":99}"#.utf8).write(to: store.root.appendingPathComponent("library.json"))
        await assertThrows(.newerSchema(found: 99, supported: 1)) { try await self.store.loadLibrary() }
    }

    func testDamagedLibraryFileDoesNotHideNotebooks() async throws {
        let notebook = try await makeNotebook("Still here", folder: UUID())
        try Data("{".utf8).write(to: store.root.appendingPathComponent("library.json"))
        let library = try await store.loadLibrary()
        XCTAssertEqual(library.notebooks.map(\.id), [notebook.id])
        let names = try FileManager.default.contentsOfDirectory(atPath: store.root.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("library.damaged-") })
    }

    func testDamagedInkIsReportedNotReturned() async throws {
        let notebook = try await makeNotebook()
        let layer = try await store.openNotebook(notebook.id).document.pages[0].activeLayerID
        try await store.save(notebook: notebook.id, document: nil, ink: [layer: Data(repeating: 7, count: 400)])
        let url = package(notebook.id).inkURL(layer)
        var bytes = try Data(contentsOf: url)
        bytes[200] ^= 0xFF
        try bytes.write(to: url)
        await assertThrows(.damagedDrawing) { try await self.store.readInk(notebook: notebook.id, layer: layer) }
    }

    func testInterruptedWorkIsCleanedUp() async throws {
        let notebook = try await makeNotebook()
        let package = package(notebook.id)
        let stray = package.url.appendingPathComponent(".tmp-123")
        try Data("half".utf8).write(to: stray)
        let orphan = package.inkURL(UUID())
        try Data("orphan".utf8).write(to: orphan)
        let staging = store.root.appendingPathComponent(".staging/half-import")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let relaunched = try WorkspaceStore(root: store.root)
        _ = try await relaunched.openNotebook(notebook.id)
        for url in [stray, orphan, staging] { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.path) }
    }

    /// Purging renames first and deletes second, so a crash in between must not leave a listed notebook.
    func testInterruptedPurgeDoesNotResurface() async throws {
        let notebook = try await makeNotebook()
        let staging = store.root.appendingPathComponent(".staging/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: package(notebook.id).url, to: staging.appendingPathComponent("x.noteengine"))
        let library = try await WorkspaceStore(root: store.root).loadLibrary()
        XCTAssertTrue(library.notebooks.isEmpty && library.damaged.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
    }

    func testInvalidStructureIsNeverSaved() async throws {
        let notebook = try await makeNotebook()
        var document = try await store.openNotebook(notebook.id).document
        document.pages.append(document.pages[0])
        let duplicated = document
        await assertThrows { try await self.store.save(notebook: notebook.id, document: duplicated, ink: [:]) }
        let reopened = try await store.openNotebook(notebook.id)
        XCTAssertEqual(reopened.document.pages.count, 1)
    }

    func testStorageUsage() async throws {
        let pdf = try await makePDFNotebook(), other = try await makeNotebook()
        let layer = try await store.openNotebook(other.id).document.pages[0].activeLayerID
        try await store.save(notebook: other.id, document: nil, ink: [layer: Data(count: 100)])
        var usage = try await store.storageUsage()
        XCTAssertEqual(usage.handwriting, 120)
        XCTAssertEqual(usage.importedFiles, 18)
        XCTAssertGreaterThan(usage.metadata, 0)
        try await store.moveToTrash(pdf.id)
        usage = try await store.storageUsage()
        XCTAssertEqual(usage.importedFiles, 0)
        XCTAssertGreaterThan(usage.recentlyDeleted, 18)
    }
}
