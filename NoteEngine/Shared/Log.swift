import os

/// Local diagnostics only (Console.app). Never log note content or titles.
enum Log {
    private static let subsystem = "app.noteengine"
    static let storage = Logger(subsystem: subsystem, category: "storage")
    static let rendering = Logger(subsystem: subsystem, category: "rendering")
    static let search = Logger(subsystem: subsystem, category: "search")
}
