import Foundation

/// A saved state of a notebook that can be brought back.
public struct NotebookVersion: Identifiable, Hashable, Sendable, Codable {
    public enum Reason: String, Hashable, Sendable, Codable {
        /// Saved while editing; thinned out as it ages.
        case automatic
        /// Saved by the user; kept until the user deletes it.
        case manual
        /// Saved before a restore, so that the restore itself can be undone.
        case beforeRestore
    }

    public let id: UUID
    public let createdAt: Date
    public let reason: Reason
    public let name: String?
    public let pageCount: Int
    /// Layer id → file name in `versions/ink`. Layers without ink are absent.
    let ink: [String: String]

    /// Which versions to delete so that history stays useful without growing for ever: everything
    /// of the last day, then one per day for a month, then one per week for a year.
    static func expired(_ versions: [NotebookVersion], now: Date) -> [NotebookVersion] {
        let day: TimeInterval = 24 * 60 * 60
        var kept = Set<Int>()
        return versions.sorted { $0.createdAt > $1.createdAt }.filter { version in
            guard version.reason != .manual else { return false }
            let age = now.timeIntervalSince(version.createdAt)
            let dayNumber = Int((version.createdAt.timeIntervalSince1970 / day).rounded(.down))
            switch age {
            case ..<day: return false
            case ..<(30 * day): return !kept.insert(dayNumber).inserted
            case ..<(365 * day): return !kept.insert(-1 - dayNumber / 7).inserted
            default: return true
            }
        }
    }
}

/// `versions/` inside a notebook package.
///
///     versions/<id>.json            description of the version
///     versions/<id>.document.json   page structure at that time
///     versions/ink/<layer>-<checksum>-<length>.ink
///
/// Ink files are hard links to the files in `ink/`. Those are only ever replaced, never changed, so
/// a version costs space only for layers that were edited afterwards, and versions share files.
struct VersionStore {
    let package: NotebookPackage
    private var directory: URL { package.url.appendingPathComponent(Self.directoryName, isDirectory: true) }
    private var inkDirectory: URL { directory.appendingPathComponent("ink", isDirectory: true) }
    private var fileManager: FileManager { .default }

    static let directoryName = "versions"

    private func infoURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }
    private func documentURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).document.json") }

    /// Newest first. Descriptions that cannot be read are skipped and reported through `isComplete`.
    func all() -> (versions: [NotebookVersion], isComplete: Bool) {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        let ids = names.filter { $0.hasSuffix(".json") && !$0.hasSuffix(".document.json") }
        let versions = ids.compactMap { name in
            try? DocumentCoding.decode(
                NotebookVersion.self, from: Data(contentsOf: directory.appendingPathComponent(name)))
        }
        return (versions.sorted { $0.createdAt > $1.createdAt }, versions.count == ids.count)
    }

    /// Saves the current state. Returns nil when it equals the newest version.
    @discardableResult
    func create(_ reason: NotebookVersion.Reason, name: String?, now: Date) throws -> NotebookVersion? {
        let document = try package.readDocument().value
        let data = try DocumentCoding.encode(document)
        var ink: [String: String] = [:]
        for layer in document.layerIDs { ink[layer.uuidString] = Self.inkName(of: package.inkURL(layer), layer: layer) }
        // A version the user asks for is saved even if nothing changed: its name is the point.
        if reason != .manual, let latest = all().versions.first, latest.ink == ink,
           (try? Data(contentsOf: documentURL(latest.id))) == data { return nil }

        try fileManager.createDirectory(at: inkDirectory, withIntermediateDirectories: true)
        for (layer, name) in ink {
            let source = package.inkDirectory.appendingPathComponent("\(layer).ink")
            let target = inkDirectory.appendingPathComponent(name)
            guard !fileManager.fileExists(atPath: target.path) else { continue }
            do { try fileManager.linkItem(at: source, to: target) } catch { try fileManager.copyItem(at: source, to: target) }
        }
        let version = NotebookVersion(
            id: UUID(), createdAt: now, reason: reason, name: name, pageCount: document.pages.count, ink: ink)
        // The description comes last: without it, an interrupted version does not exist.
        try AtomicFile.write(data, to: documentURL(version.id))
        try AtomicFile.write(DocumentCoding.encode(version), to: infoURL(version.id))
        try removeExpired(now: now)
        return version
    }

    func document(of version: NotebookVersion) throws -> NotebookDocument {
        let document = try SchemaMigrator.document.decode(
            NotebookDocument.self, from: Data(contentsOf: documentURL(version.id)))
        try NotebookPackage.validate(document)
        return document
    }

    func ink(of version: NotebookVersion, layer: UUID) throws -> Data? {
        guard let name = version.ink[layer.uuidString] else { return nil }
        // The name comes from a file that may have been imported; it must not lead elsewhere.
        guard name == (name as NSString).lastPathComponent, !name.hasPrefix("."),
              let data = try? Data(contentsOf: inkDirectory.appendingPathComponent(name)) else {
            throw NoteEngineError.damagedDrawing
        }
        return try InkFile.unwrap(data)
    }

    /// Whether a layer has the same ink now as in the version.
    func isInkUnchanged(_ layer: UUID, in version: NotebookVersion) -> Bool {
        Self.inkName(of: package.inkURL(layer), layer: layer) == version.ink[layer.uuidString]
    }

    func delete(_ ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        for id in ids {
            try fileManager.removeItem(at: infoURL(id))
            try? fileManager.removeItem(at: documentURL(id))
        }
        // An unreadable description may refer to any file, so nothing is cleaned up next to one.
        let (remaining, isComplete) = all()
        guard isComplete else { return }
        let used = Set(remaining.flatMap(\.ink.values))
        for name in (try? fileManager.contentsOfDirectory(atPath: inkDirectory.path)) ?? [] where !used.contains(name) {
            try? fileManager.removeItem(at: inkDirectory.appendingPathComponent(name))
        }
    }

    private func removeExpired(now: Date) throws {
        try delete(Set(NotebookVersion.expired(all().versions, now: now).map(\.id)))
    }

    /// Identifies ink by layer, checksum and length, read from the header only. Nil without a file.
    private static func inkName(of url: URL, layer: UUID) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: InkFile.headerSize)) ?? Data()
        return "\(layer.uuidString)-\(InkFile.identity(ofHeader: header)).ink"
    }
}
