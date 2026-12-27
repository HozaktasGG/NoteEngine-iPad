import Foundation

public enum NoteEngineError: Error, Equatable, LocalizedError {
    case newerSchema(found: Int, supported: Int)
    case missingMigration(from: Int)
    case unreadable(String)
    case damagedDrawing
    case notebookNotFound
    case invalidPDF
    case invalidArchive(String)
    case fileOperation(String)

    public var errorDescription: String? {
        switch self {
        case .newerSchema(let found, let supported):
            "This was created by a newer version of NoteEngine (format \(found); this version reads up to \(supported)). Update the app to open it. Nothing was changed."
        case .missingMigration(let version):
            "Format \(version) cannot be upgraded by this version of NoteEngine."
        case .unreadable(let name):
            "\(name) is damaged and could not be read."
        case .damagedDrawing:
            "The handwriting on this page is damaged. The original file was kept."
        case .notebookNotFound:
            "This notebook no longer exists."
        case .invalidPDF:
            "This PDF could not be read. It may be damaged or password-protected."
        case .invalidArchive(let reason):
            "The file could not be imported: \(reason)"
        case .fileOperation(let reason):
            "The file could not be written: \(reason)"
        }
    }
}
