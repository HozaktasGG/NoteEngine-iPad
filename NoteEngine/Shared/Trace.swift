import Foundation

/// TEMPORARY: writes timestamps for the slow export in UI tests.
enum Trace {
    private static let lock = NSLock()
    private static let start = Date()
    private static let handle: FileHandle? = {
        guard CommandLine.arguments.contains("-uiTesting") else { return nil }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("trace-\(Int(Date().timeIntervalSince1970)).txt")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try? FileHandle(forWritingTo: url)
    }()

    static func log(_ text: String) {
        lock.withLock {
            guard let handle else { return }
            let line = String(format: "%7.2f %@ %@\n", Date().timeIntervalSince(start), Thread.isMainThread ? "main" : "back", text)
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}
