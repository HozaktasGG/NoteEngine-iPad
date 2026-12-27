import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Crash-safe file replacement: write a temporary sibling, flush it to storage, then `rename(2)`
/// over the destination. A reader sees the old file or the new one, never a partial one.
enum AtomicFile {
    static let previousSuffix = ".prev"
    static let temporaryPrefix = ".tmp-"

    /// - Parameter keepPrevious: keeps the replaced version as `<name>.prev` for `readRecovering`.
    static func write(_ data: Data, to url: URL, keepPrevious: Bool = false) throws {
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(temporaryPrefix + UUID().uuidString)
        do {
            try data.write(to: temporary)
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
            if keepPrevious, FileManager.default.fileExists(atPath: url.path) {
                let previous = previousURL(of: url)
                try? FileManager.default.removeItem(at: previous)
                // A hard link costs nothing; the rename below then detaches the live name from it.
                try? FileManager.default.linkItem(at: url, to: previous)
            }
            guard rename(temporary.path, url.path) == 0 else {
                throw NoteEngineError.fileOperation(String(cString: strerror(errno)))
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    static func previousURL(of url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + previousSuffix)
    }

    /// Reads `url`; if it is missing or damaged, falls back to the previous version.
    static func readRecovering<T>(_ url: URL, _ decode: (Data) throws -> T) throws -> (value: T, recovered: Bool) {
        do {
            return (try decode(Data(contentsOf: url)), false)
        } catch let error as NoteEngineError where error.isVersionMismatch {
            throw error // Intact, just newer. Falling back would silently show old content.
        } catch {
            guard let data = try? Data(contentsOf: previousURL(of: url)), let value = try? decode(data) else {
                throw error
            }
            return (value, true)
        }
    }

    static func isInternal(_ name: String) -> Bool {
        name.hasPrefix(temporaryPrefix) || name.hasSuffix(previousSuffix) || name == ".DS_Store"
    }
}

extension NoteEngineError {
    var isVersionMismatch: Bool {
        switch self {
        case .newerSchema, .missingMigration: true
        default: false
        }
    }
}
