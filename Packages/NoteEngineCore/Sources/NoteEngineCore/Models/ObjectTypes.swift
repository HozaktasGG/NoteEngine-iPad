import Foundation

/// A photo or picture. The payload names the asset with the original file.
public struct ImageObject: Hashable, Sendable {
    public static let objectType = "image"
    public var assetID: UUID

    public init(assetID: UUID) { self.assetID = assetID }

    public init?(_ object: CanvasObject) {
        guard object.type == Self.objectType, let id = object.payload.uuid("assetID") else { return nil }
        assetID = id
    }

    public var payload: JSONValue { .object(["assetID": .string(assetID.uuidString)]) }
}

/// Ink and objects that move and scale as one. Coordinates inside are relative to the group's own
/// frame at its original size. The ink is an asset in the format of the layers' ink files.
public struct ObjectGroup: Hashable, Sendable {
    public static let objectType = "group"

    public var width: Double
    public var height: Double
    /// Back to front, below the ink.
    public var children: [CanvasObject]
    public var inkAssetID: UUID?

    public init(width: Double, height: Double, children: [CanvasObject], inkAssetID: UUID?) {
        self.width = width
        self.height = height
        self.children = children
        self.inkAssetID = inkAssetID
    }

    public init?(_ object: CanvasObject) {
        guard object.type == Self.objectType, let width = object.payload["width"]?.doubleValue,
              let height = object.payload["height"]?.doubleValue, width > 0, height > 0,
              case .array(let children)? = object.payload["children"] else { return nil }
        self.width = width
        self.height = height
        self.children = children.compactMap { $0.decoded(CanvasObject.self) }
        guard self.children.count == children.count else { return nil } // Never ungroup into less than there was.
        inkAssetID = object.payload.uuid("inkAssetID")
    }

    public var payload: JSONValue {
        var values: [String: JSONValue] = [
            // Encoded, so that a whole number equals itself after it was saved and read again.
            "width": JSONValue(encoding: width), "height": JSONValue(encoding: height), "children": .array(children.map(JSONValue.init(encoding:))),
        ]
        if let inkAssetID { values["inkAssetID"] = .string(inkAssetID.uuidString) }
        return .object(values)
    }
}

extension CanvasObject {
    /// Every file this object needs, including those of grouped objects.
    public var assetIDs: Set<UUID> {
        if let clip = PDFClip(self) { return [clip.assetID] }
        if let image = ImageObject(self) { return [image.assetID] }
        if let group = ObjectGroup(self) {
            return group.children.reduce(into: Set([group.inkAssetID].compactMap { $0 })) { $0.formUnion($1.assetIDs) }
        }
        return []
    }

    /// A copy with fresh ids, for this object and everything grouped in it.
    public func withFreshIDs() -> CanvasObject {
        var copy = self
        copy.id = UUID()
        if var group = ObjectGroup(self) {
            group.children = group.children.map { $0.withFreshIDs() }
            copy.payload = group.payload
        }
        return copy
    }
}

extension JSONValue {
    public var doubleValue: Double? {
        switch self {
        case .number(let value): value
        case .integer(let value): Double(value)
        default: nil
        }
    }

    func uuid(_ key: String) -> UUID? {
        guard case .string(let string)? = self[key] else { return nil }
        return UUID(uuidString: string)
    }

    init<T: Encodable>(encoding value: T) {
        // Model types always encode to valid JSON.
        self = (try? DocumentCoding.decode(JSONValue.self, from: DocumentCoding.encode(value))) ?? .null
    }

    func decoded<T: Decodable>(_ type: T.Type) -> T? {
        (try? DocumentCoding.encode(self)).flatMap { try? DocumentCoding.decode(type, from: $0) }
    }
}
