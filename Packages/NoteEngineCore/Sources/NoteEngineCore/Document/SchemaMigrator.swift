import Foundation

/// Upgrades older JSON files one version at a time before they are decoded into model types.
///
/// To change a schema: raise the type's `currentSchemaVersion`, add a step keyed by the version it
/// upgrades *from*, and add a fixture of the old format to the tests. Never edit an existing step.
struct SchemaMigrator: Sendable {
    typealias Step = @Sendable (inout JSONValue) throws -> Void

    let currentVersion: Int
    let steps: [Int: Step]

    static let manifest = SchemaMigrator(currentVersion: NotebookManifest.currentSchemaVersion, steps: [:])
    static let document = SchemaMigrator(currentVersion: NotebookDocument.currentSchemaVersion, steps: [:])
    static let library = SchemaMigrator(currentVersion: LibraryFile.currentSchemaVersion, steps: [:])

    private struct VersionProbe: Decodable { let schemaVersion: Int }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let found = try DocumentCoding.decode(VersionProbe.self, from: data).schemaVersion
        if found == currentVersion { return try DocumentCoding.decode(type, from: data) }
        guard found < currentVersion else {
            throw NoteEngineError.newerSchema(found: found, supported: currentVersion)
        }
        var json = try DocumentCoding.decode(JSONValue.self, from: data)
        for version in found..<currentVersion {
            guard let step = steps[version] else { throw NoteEngineError.missingMigration(from: version) }
            try step(&json)
            json["schemaVersion"] = .integer(Int64(version + 1))
        }
        return try DocumentCoding.decode(type, from: DocumentCoding.encode(json))
    }
}
