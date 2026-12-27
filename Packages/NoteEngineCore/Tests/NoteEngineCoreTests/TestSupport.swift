import Foundation
import XCTest
@testable import NoteEngineCore

/// Gives every test its own empty workspace directory.
class WorkspaceTestCase: XCTestCase {
    var directory: URL!
    var store: WorkspaceStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = try WorkspaceStore(root: directory.appendingPathComponent("Workspace"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func package(_ id: UUID, in store: WorkspaceStore? = nil) -> NotebookPackage {
        NotebookPackage(url: (store ?? self.store).notebooksDirectory.appendingPathComponent("\(id.uuidString).noteengine"))
    }

    func makeNotebook(_ title: String = "Notes", folder: UUID? = nil) async throws -> NotebookManifest {
        try await store.createNotebook(title: title, folderID: folder, paper: Paper(), pageSize: .a4)
    }

    func makePDFNotebook(_ title: String = "Lecture") async throws -> NotebookManifest {
        let pdf = file("lecture.pdf")
        try Data("%PDF-1.4 fake body".utf8).write(to: pdf)
        return try await store.importPDF(
            from: pdf, title: title, folderID: nil, pageSizes: [.a4, .a4.swapped], defaultPaper: Paper())
    }

    func assertThrows<T>(
        _ expected: NoteEngineError? = nil, _ body: () async throws -> T, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await body()
            XCTFail("Expected an error", file: file, line: line)
        } catch {
            if let expected { XCTAssertEqual(error as? NoteEngineError, expected, file: file, line: line) }
        }
    }
}
