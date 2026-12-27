import Foundation

public enum PageBackground: Hashable, Sendable, Codable {
    case paper(Paper)
    /// A page of an imported PDF asset. `rotation` is the clockwise rotation the user added, in degrees (0, 90, 180, 270).
    case pdf(assetID: UUID, pageIndex: Int, rotation: Int)

    private enum CodingKeys: String, CodingKey { case type, paper, assetID, pageIndex, rotation }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "paper":
            self = .paper(try container.decode(Paper.self, forKey: .paper))
        case "pdf":
            self = .pdf(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                pageIndex: try container.decode(Int.self, forKey: .pageIndex),
                rotation: try container.decodeIfPresent(Int.self, forKey: .rotation) ?? 0
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unknown page background '\(type)'")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .paper(let paper):
            try container.encode("paper", forKey: .type)
            try container.encode(paper, forKey: .paper)
        case .pdf(let assetID, let pageIndex, let rotation):
            try container.encode("pdf", forKey: .type)
            try container.encode(assetID, forKey: .assetID)
            try container.encode(pageIndex, forKey: .pageIndex)
            try container.encode(rotation, forKey: .rotation)
        }
    }

    public var pdfAssetID: UUID? {
        if case .pdf(let assetID, _, _) = self { return assetID }
        return nil
    }
}

/// Anything on a layer that is not ink: text, images, equations, graphs, CAD, circuits…
///
/// `type` is an open string and `payload` is untyped JSON on purpose. Later phases add object
/// types without a schema change, and an older build keeps objects it cannot display.
public struct CanvasObject: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var type: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Clockwise rotation about the centre, in degrees.
    public var rotation: Double
    public var payload: JSONValue

    public init(
        id: UUID = UUID(), type: String, x: Double, y: Double, width: Double, height: Double,
        rotation: Double = 0, payload: JSONValue = .object([:])
    ) {
        self.id = id
        self.type = type
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rotation = rotation
        self.payload = payload
    }
}

/// Layers are ordered back to front. A layer owns one ink drawing (stored in its own file, named
/// after the layer id) and any number of objects.
public struct Layer: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var name: String
    public var isVisible: Bool
    public var isLocked: Bool
    public var opacity: Double
    public var objects: [CanvasObject]

    public init(
        id: UUID = UUID(), name: String = "Handwriting", isVisible: Bool = true,
        isLocked: Bool = false, opacity: Double = 1, objects: [CanvasObject] = []
    ) {
        self.id = id
        self.name = name
        self.isVisible = isVisible
        self.isLocked = isLocked
        self.opacity = opacity
        self.objects = objects
    }
}

public struct Page: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    /// Displayed size. Rotating a page swaps its sides and transforms its content.
    public var size: PageSize
    public var background: PageBackground
    public var layers: [Layer]
    public var activeLayerID: UUID
    /// Title of the user's bookmark on this page; nil without a bookmark.
    public var bookmark: String?

    public init(id: UUID = UUID(), size: PageSize, background: PageBackground, layers: [Layer] = [Layer()]) {
        precondition(!layers.isEmpty, "A page always has at least one layer")
        self.id = id
        self.size = size
        self.background = background
        self.layers = layers
        self.activeLayerID = layers[layers.count - 1].id
    }

    public var activeLayer: Layer {
        layers.first { $0.id == activeLayerID } ?? layers[layers.count - 1]
    }
}
