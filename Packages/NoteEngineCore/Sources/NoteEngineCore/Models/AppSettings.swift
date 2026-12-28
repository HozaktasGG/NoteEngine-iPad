import Foundation

public enum AppTheme: String, Hashable, Sendable, Codable, CaseIterable {
    case dark, light, system
    public var displayName: String { rawValue.capitalized }
}

/// User preferences, stored in the workspace so that a backup includes them.
/// Missing keys fall back to defaults: adding a setting never needs a migration.
public struct AppSettings: Hashable, Sendable, Codable {
    public var theme: AppTheme = .dark
    public var accent: HexColor = AppSettings.accents[0]
    public var defaultPaper = Paper()
    public var defaultPageSize: PageSize = .a4
    /// When off, fingers scroll and only Apple Pencil draws.
    public var allowsFingerDrawing = false
    public var showsPageStrip = true
    public var tools = ToolSettings()
    public var toolbar = ToolbarLayout()
    public var selectionFilter = SelectionFilter()
    public var lastBackupAt: Date?

    public static let accents = [
        HexColor(rgb: 0x8B75FF), HexColor(rgb: 0x648DFF), HexColor(rgb: 0x2FB8A6), HexColor(rgb: 0xF29B54),
        HexColor(rgb: 0xE86AA6),
    ]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case theme, accent, defaultPaper, defaultPageSize, allowsFingerDrawing, showsPageStrip, tools, toolbar, selectionFilter, lastBackupAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A single unreadable value must not discard the remaining preferences.
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? container.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        let defaults = AppSettings()
        theme = value(.theme, defaults.theme)
        accent = value(.accent, defaults.accent)
        defaultPaper = value(.defaultPaper, defaults.defaultPaper)
        defaultPageSize = value(.defaultPageSize, defaults.defaultPageSize)
        allowsFingerDrawing = value(.allowsFingerDrawing, defaults.allowsFingerDrawing)
        showsPageStrip = value(.showsPageStrip, defaults.showsPageStrip)
        tools = value(.tools, defaults.tools)
        toolbar = value(.toolbar, defaults.toolbar)
        selectionFilter = value(.selectionFilter, defaults.selectionFilter)
        lastBackupAt = value(.lastBackupAt, defaults.lastBackupAt)
    }
}
