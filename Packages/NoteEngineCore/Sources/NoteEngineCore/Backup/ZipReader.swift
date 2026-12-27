import Foundation

/// Reads archives produced by `ZipWriter`. Input is untrusted: every offset and size is checked
/// against the file, paths may not leave the destination, and all checksums are verified.
struct ZipReader {
    struct Entry: Hashable {
        let path: String
        let checksum: UInt32
        let size: UInt64
        let headerOffset: UInt64
    }

    let url: URL
    let entries: [Entry]

    private static func invalid(_ reason: String) -> NoteEngineError { .invalidArchive(reason) }

    init(url: URL) throws {
        self.url = url
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: url) } catch { throw Self.invalid("it cannot be opened.") }
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()

        // End-of-central-directory record: 22 bytes plus an optional comment of up to 64 KB.
        let tailSize = min(fileSize, 22 + 65_535 + 20)
        let tail = try Self.read(handle, at: fileSize - tailSize, count: Int(tailSize), fileSize: fileSize)
        guard tail.count >= 22, let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
            tail.readLE(UInt32.self, at: $0) == 0x0605_4B50
        }) else { throw Self.invalid("it is incomplete or not a NoteEngine file.") }

        var count = UInt64(tail.readLE(UInt16.self, at: end + 10) ?? 0)
        var directorySize = UInt64(tail.readLE(UInt32.self, at: end + 12) ?? 0)
        var directoryOffset = UInt64(tail.readLE(UInt32.self, at: end + 16) ?? 0)
        if tail.readLE(UInt32.self, at: end - 20) == 0x0706_4B50,
           let recordOffset = tail.readLE(UInt64.self, at: end - 12) {
            let record = try Self.read(handle, at: recordOffset, count: 56, fileSize: fileSize)
            guard record.readLE(UInt32.self, at: 0) == 0x0606_4B50 else { throw Self.invalid("its index is damaged.") }
            count = record.readLE(UInt64.self, at: 32) ?? 0
            directorySize = record.readLE(UInt64.self, at: 40) ?? 0
            directoryOffset = record.readLE(UInt64.self, at: 48) ?? 0
        }
        guard directorySize <= 256 << 20 else { throw Self.invalid("its index is damaged.") }
        let directory = try Self.read(handle, at: directoryOffset, count: Int(directorySize), fileSize: fileSize)

        var entries: [Entry] = []
        var paths = Set<String>()
        var cursor = 0
        var totalSize: UInt64 = 0
        while cursor < directory.count {
            guard directory.readLE(UInt32.self, at: cursor) == 0x0201_4B50,
                  let method = directory.readLE(UInt16.self, at: cursor + 10),
                  let checksum = directory.readLE(UInt32.self, at: cursor + 16),
                  let size = directory.readLE(UInt32.self, at: cursor + 24),
                  let nameLength = directory.readLE(UInt16.self, at: cursor + 28),
                  let extraLength = directory.readLE(UInt16.self, at: cursor + 30),
                  let commentLength = directory.readLE(UInt16.self, at: cursor + 32),
                  let shortOffset = directory.readLE(UInt32.self, at: cursor + 42) else {
                throw Self.invalid("its index is damaged.")
            }
            let nameStart = cursor + 46
            let extraStart = nameStart + Int(nameLength)
            let next = extraStart + Int(extraLength) + Int(commentLength)
            guard next <= directory.count,
                  let path = String(data: directory.subdata(in: nameStart..<extraStart), encoding: .utf8) else {
                throw Self.invalid("its index is damaged.")
            }
            cursor = next
            if path.hasSuffix("/") { continue }
            guard method == 0 else { throw Self.invalid("it was re-compressed by another program.") }
            guard Self.isSafe(path), paths.insert(path).inserted else { throw Self.invalid("it contains invalid paths.") }
            var offset = UInt64(shortOffset)
            if shortOffset == .max {
                guard directory.readLE(UInt16.self, at: extraStart) == 0x0001,
                      let longOffset = directory.readLE(UInt64.self, at: extraStart + 4) else {
                    throw Self.invalid("its index is damaged.")
                }
                offset = longOffset
            }
            totalSize += UInt64(size)
            entries.append(Entry(path: path, checksum: checksum, size: UInt64(size), headerOffset: offset))
        }
        // Stored entries cannot add up to more than the archive; overlapping ones ("zip bombs") would.
        guard totalSize <= fileSize, count >= UInt64(entries.count) else { throw Self.invalid("its index is damaged.") }
        self.entries = entries
    }

    func data(at path: String) throws -> Data? {
        guard let entry = entries.first(where: { $0.path == path }) else { return nil }
        var result = Data()
        try read(entry) { result.append($0) }
        return result
    }

    func extractAll(to directory: URL) throws {
        for entry in entries {
            let destination = directory.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                throw NoteEngineError.fileOperation("cannot create \(entry.path)")
            }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            try read(entry) { try output.write(contentsOf: $0) }
        }
    }

    private func read(_ entry: Entry, _ consume: (Data) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        let header = try Self.read(handle, at: entry.headerOffset, count: 30, fileSize: fileSize)
        guard header.readLE(UInt32.self, at: 0) == 0x0403_4B50,
              let nameLength = header.readLE(UInt16.self, at: 26),
              let extraLength = header.readLE(UInt16.self, at: 28) else { throw Self.invalid("it is damaged.") }
        try handle.seek(toOffset: entry.headerOffset + 30 + UInt64(nameLength) + UInt64(extraLength))
        var remaining = entry.size
        var checksum = CRC32()
        while remaining > 0 {
            try withChunkPool {
                guard let chunk = try handle.read(upToCount: Int(min(remaining, 1 << 20))), !chunk.isEmpty else {
                    throw Self.invalid("it is incomplete.")
                }
                checksum.update(chunk)
                remaining -= UInt64(chunk.count)
                try consume(chunk)
            }
        }
        guard checksum.value == entry.checksum else { throw Self.invalid("“\(entry.path)” is damaged.") }
    }

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int, fileSize: UInt64) throws -> Data {
        guard offset <= fileSize, UInt64(count) <= fileSize - offset else { throw invalid("it is incomplete.") }
        try handle.seek(toOffset: offset)
        guard count > 0 else { return Data() }
        guard let data = try handle.read(upToCount: count), data.count == count else {
            throw invalid("it is incomplete.")
        }
        return data
    }

    static func isSafe(_ path: String) -> Bool {
        !path.isEmpty && !path.contains("\\") && !path.contains("\0")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0 != "." && $0 != ".."
            }
    }
}
