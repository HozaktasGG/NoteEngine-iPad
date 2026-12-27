import Foundation

/// On-disk wrapper around serialized ink, so damage is detected instead of being drawn or, worse,
/// overwritten. The payload is opaque here (PencilKit's `PKDrawing` data).
///
/// Layout, little-endian: `"NEIK"` · version `u16` · reserved `u16` · payload length `u64` · CRC-32 `u32` · payload
enum InkFile {
    private static let magic = Data("NEIK".utf8)
    static let headerSize = 20
    private static let version: UInt16 = 1

    static func wrap(_ payload: Data) -> Data {
        var data = Data(capacity: headerSize + payload.count)
        data.append(magic)
        data.appendLE(version)
        data.appendLE(UInt16(0))
        data.appendLE(UInt64(payload.count))
        data.appendLE(CRC32.checksum(payload))
        data.append(payload)
        return data
    }

    /// Checksum and length as recorded in the header, for telling two versions of a drawing apart.
    static func identity(ofHeader header: Data) -> String {
        guard let length = header.readLE(UInt64.self, at: 8), let checksum = header.readLE(UInt32.self, at: 16) else {
            return "damaged"
        }
        return "\(String(checksum, radix: 16))-\(length)"
    }

    static func unwrap(_ data: Data) throws -> Data {
        guard data.count >= headerSize, data.prefix(4) == magic,
              let fileVersion = data.readLE(UInt16.self, at: 4),
              let length = data.readLE(UInt64.self, at: 8),
              let checksum = data.readLE(UInt32.self, at: 16) else { throw NoteEngineError.damagedDrawing }
        guard fileVersion <= version else {
            throw NoteEngineError.newerSchema(found: Int(fileVersion), supported: Int(version))
        }
        let payload = data.dropFirst(headerSize)
        guard UInt64(payload.count) == length, CRC32.checksum(payload) == checksum else {
            throw NoteEngineError.damagedDrawing
        }
        return Data(payload)
    }
}
