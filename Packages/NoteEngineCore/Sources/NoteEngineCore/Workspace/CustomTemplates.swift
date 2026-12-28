import Foundation

/// A paper the user made from a PDF page or picture. Stored in the workspace as
/// `Templates/<id>.pdf` and `Templates/<id>.json`; notebooks get their own copy of the file.
public struct CustomTemplate: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var name: String
    public let size: PageSize
    public let createdAt: Date

    public init(id: UUID = UUID(), name: String, size: PageSize, createdAt: Date = .documentNow) {
        self.id = id
        self.name = name
        self.size = size
        self.createdAt = createdAt
    }
}

struct TemplateStore {
    static let directoryName = "Templates"
    let directory: URL
    private var fileManager: FileManager { .default }

    func fileURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).pdf") }
    private func infoURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    /// Entries without a readable description or file are left alone and not listed.
    func all() -> [CustomTemplate] {
        ((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasSuffix(".json") }
            .compactMap { try? DocumentCoding.decode(CustomTemplate.self, from: Data(contentsOf: directory.appendingPathComponent($0))) }
            .filter { $0.size.isValid && fileManager.fileExists(atPath: fileURL($0.id).path) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func add(_ template: CustomTemplate, file: URL) throws {
        guard template.size.isValid else { throw NoteEngineError.invalidPDF }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try AtomicFile.write(Data(contentsOf: file), to: fileURL(template.id))
        try save(template) // Last: without it, the file does not count.
    }

    func save(_ template: CustomTemplate) throws { try AtomicFile.write(DocumentCoding.encode(template), to: infoURL(template.id)) }

    func delete(_ id: UUID) throws {
        try fileManager.removeItem(at: infoURL(id))
        try? fileManager.removeItem(at: fileURL(id))
    }

    /// Adds the templates of a restored backup that are not here yet.
    func merge(_ other: TemplateStore) throws {
        let known = Set(all().map(\.id))
        for template in other.all() where !known.contains(template.id) { try add(template, file: other.fileURL(template.id)) }
    }
}
