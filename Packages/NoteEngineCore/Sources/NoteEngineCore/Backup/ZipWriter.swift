import Foundation

/// Writes standard ZIP archives without compression (method 0). PDFs and ink are already
/// compressed, and "stored" archives can be written as a stream and opened by any ZIP tool,
/// including Windows Explorer. ZIP64 records are added once the archive passes 4 GB.
final class ZipWriter {
    private struct Entry {
        let path: Data
        let checksum: UInt32
        let size: UInt32
        let offset: UInt64
    }

    private let handle: FileHandle
    private var entries: [Entry] = []
    private var offset: UInt64 = 0

    private init(handle: FileHandle) { self.handle = handle }

    /// Builds the archive in a temporary sibling and moves it into place when it is complete.
    static func create(at destination: URL, _ build: (ZipWriter) throws -> Void) throws {
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(AtomicFile.temporaryPrefix + UUID().uuidString)
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw NoteEngineError.fileOperation("cannot create \(destination.lastPathComponent)")
        }
        do {
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            let writer = ZipWriter(handle: handle)
            try build(writer)
            try writer.finish()
            try handle.synchronize()
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    func add(data: Data, path: String) throws {
        try add(path: path, chunks: { write in try write(data) })
    }

    func add(file: URL, path: String) throws {
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        try add(path: path) { write in
            var isAtEnd = false
            while !isAtEnd {
                try withChunkPool {
                    guard let chunk = try source.read(upToCount: 1 << 20), !chunk.isEmpty else {
                        isAtEnd = true
                        return
                    }
                    try write(chunk)
                }
            }
        }
    }

    private func add(path: String, chunks: ((Data) throws -> Void) throws -> Void) throws {
        let name = Data(path.utf8)
        let start = offset
        try write(Self.localHeader(name: name, checksum: 0, size: 0))
        var checksum = CRC32()
        var size: UInt64 = 0
        try chunks { chunk in
            checksum.update(chunk)
            size += UInt64(chunk.count)
            try write(chunk)
        }
        guard size < UInt64(UInt32.max) else {
            throw NoteEngineError.fileOperation("\(path) is larger than 4 GB")
        }
        // The size and checksum are known only now; go back and fill in the header.
        try handle.seek(toOffset: start)
        try handle.write(contentsOf: Self.localHeader(name: name, checksum: checksum.value, size: UInt32(size)))
        try handle.seek(toOffset: offset)
        entries.append(Entry(path: name, checksum: checksum.value, size: UInt32(size), offset: start))
    }

    private func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
        offset += UInt64(data.count)
    }

    private static let utf8Flag: UInt16 = 1 << 11
    private static let fixedDate: UInt16 = 0x21 // 1980-01-01; real dates are in the JSON files.

    private static func localHeader(name: Data, checksum: UInt32, size: UInt32) -> Data {
        var data = Data()
        data.appendLE(UInt32(0x0403_4B50))
        data.appendLE(UInt16(20))
        data.appendLE(utf8Flag)
        data.appendLE(UInt16(0)) // stored
        data.appendLE(UInt16(0))
        data.appendLE(fixedDate)
        data.appendLE(checksum)
        data.appendLE(size)
        data.appendLE(size)
        data.appendLE(UInt16(name.count))
        data.appendLE(UInt16(0))
        data.append(name)
        return data
    }

    private func finish() throws {
        let directoryStart = offset
        for entry in entries {
            let needsZip64 = entry.offset >= UInt64(UInt32.max)
            var data = Data()
            data.appendLE(UInt32(0x0201_4B50))
            data.appendLE(UInt16(45))
            data.appendLE(UInt16(needsZip64 ? 45 : 20))
            data.appendLE(Self.utf8Flag)
            data.appendLE(UInt16(0))
            data.appendLE(UInt16(0))
            data.appendLE(Self.fixedDate)
            data.appendLE(entry.checksum)
            data.appendLE(entry.size)
            data.appendLE(entry.size)
            data.appendLE(UInt16(entry.path.count))
            data.appendLE(UInt16(needsZip64 ? 12 : 0))
            data.appendLE(UInt16(0))
            data.appendLE(UInt16(0))
            data.appendLE(UInt16(0))
            data.appendLE(UInt32(0))
            data.appendLE(needsZip64 ? UInt32.max : UInt32(entry.offset))
            data.append(entry.path)
            if needsZip64 {
                data.appendLE(UInt16(0x0001))
                data.appendLE(UInt16(8))
                data.appendLE(entry.offset)
            }
            try write(data)
        }
        let directorySize = offset - directoryStart
        if entries.count >= Int(UInt16.max) || directoryStart >= UInt64(UInt32.max) {
            let recordStart = offset
            var data = Data()
            data.appendLE(UInt32(0x0606_4B50))
            data.appendLE(UInt64(44))
            data.appendLE(UInt16(45))
            data.appendLE(UInt16(45))
            data.appendLE(UInt32(0))
            data.appendLE(UInt32(0))
            data.appendLE(UInt64(entries.count))
            data.appendLE(UInt64(entries.count))
            data.appendLE(directorySize)
            data.appendLE(directoryStart)
            data.appendLE(UInt32(0x0706_4B50))
            data.appendLE(UInt32(0))
            data.appendLE(recordStart)
            data.appendLE(UInt32(1))
            try write(data)
        }
        var end = Data()
        end.appendLE(UInt32(0x0605_4B50))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(clamping: entries.count))
        end.appendLE(UInt16(clamping: entries.count))
        end.appendLE(UInt32(clamping: directorySize))
        end.appendLE(UInt32(clamping: directoryStart))
        end.appendLE(UInt16(0))
        try write(end)
    }
}

/// Releases Foundation's temporary buffers after each chunk; copying a large PDF would otherwise
/// hold all of it in memory on Apple platforms.
func withChunkPool(_ body: () throws -> Void) rethrows {
    #if canImport(ObjectiveC)
    try autoreleasepool(invoking: body)
    #else
    try body()
    #endif
}
