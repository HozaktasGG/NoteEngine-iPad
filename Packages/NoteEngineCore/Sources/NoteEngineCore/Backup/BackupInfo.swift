import Foundation

/// `backup.json`, the first entry of a `.noteenginebackup` file.
public struct BackupInfo: Hashable, Sendable, Codable {
    static let fileName = "backup.json"
    static let contentPrefix = "Workspace/"
    public static let currentFormatVersion = 1
    public static let fileExtension = "noteenginebackup"

    public var formatVersion = BackupInfo.currentFormatVersion
    public var createdAt: Date
    public var appVersion: String
    public var notebookCount: Int
    public var fileCount: Int
    public var totalBytes: Int64
}

public enum RestoreMode: Sendable {
    /// Adds what is missing. A notebook that exists in both but differs is added as a second copy.
    case merge
    /// Makes the workspace look like the backup. Current notebooks move to Recently Deleted.
    case replace
}

public struct RestoreSummary: Hashable, Sendable {
    public var restored = 0
    public var addedAsCopy = 0
    public var unchanged = 0
    public var movedToTrash = 0
    /// Settings from the backup; only set by `.replace`.
    public var settings: AppSettings?
    public var backupDate: Date?
}
