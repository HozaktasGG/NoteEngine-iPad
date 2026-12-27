import Foundation
import NoteEngineCore
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist. A single-file ZIP archive of a notebook package.
    static let noteEngineNotebook = UTType(exportedAs: "app.noteengine.notebook")
    static let noteEngineBackup = UTType(exportedAs: "app.noteengine.backup")
}

enum TemporaryFiles {
    /// A fresh directory for one export, so the file can carry a readable name.
    static func url(named name: String, extension fileExtension: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Exports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let safe = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return directory.appendingPathComponent(String((safe.isEmpty ? "Notebook" : safe).prefix(100)))
            .appendingPathExtension(fileExtension)
    }

    static func removeAll() {
        try? FileManager.default.removeItem(
            at: FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true))
    }
}

extension URL {
    /// Runs `body` with access to a file outside the sandbox (Files, share sheet, drag and drop).
    func withSecurityScope<T>(_ body: () async throws -> T) async rethrows -> T {
        let isScoped = startAccessingSecurityScopedResource()
        defer { if isScoped { stopAccessingSecurityScopedResource() } }
        return try await body()
    }
}

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }
}
