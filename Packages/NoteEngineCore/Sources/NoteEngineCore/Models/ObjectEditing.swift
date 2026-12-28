import Foundation

/// Geometry of objects on a page. Rotation is clockwise about the centre, in degrees; y grows down.
extension CanvasObject {
    public enum Corner: CaseIterable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight
        var signs: (x: Double, y: Double) {
            switch self {
            case .topLeft: (-1, -1)
            case .topRight: (1, -1)
            case .bottomLeft: (-1, 1)
            case .bottomRight: (1, 1)
            }
        }
    }

    static let minimumSide = 24.0

    private func rotated(_ x: Double, _ y: Double, by degrees: Double) -> (x: Double, y: Double) {
        let angle = degrees * .pi / 180
        return (x * cos(angle) - y * sin(angle), x * sin(angle) + y * cos(angle))
    }

    public func contains(x: Double, y: Double) -> Bool {
        let local = rotated(x - (self.x + width / 2), y - (self.y + height / 2), by: -rotation)
        return abs(local.x) <= width / 2 && abs(local.y) <= height / 2
    }

    /// Moves the object, keeping its centre on the page so that it can always be reached again.
    public func moved(dx: Double, dy: Double, on page: PageSize) -> CanvasObject {
        var copy = self
        copy.x = min(max(x + dx, -width / 2), page.width - width / 2)
        copy.y = min(max(y + dy, -height / 2), page.height - height / 2)
        return copy
    }

    /// Drags a corner by an offset in page coordinates. Proportions are kept and the opposite corner
    /// stays where it is.
    public func resized(dragging corner: Corner, dx: Double, dy: Double) -> CanvasObject {
        let sign = corner.signs
        let local = rotated(dx, dy, by: -rotation)
        // Projection of the drag onto the diagonal.
        let growth = (sign.x * local.x * width + sign.y * local.y * height) / (width * width + height * height)
        // What is thin already, like a straight line, may stay thin: then its length counts.
        let side = min(width, height) < Self.minimumSide ? max(width, height) : min(width, height)
        let factor = max(1 + growth, min(Self.minimumSide / max(side, 1), 1))
        let toCentre = rotated(-sign.x * width / 2, -sign.y * height / 2, by: rotation)
        let anchor = (x: x + width / 2 + toCentre.x, y: y + height / 2 + toCentre.y)
        var copy = self
        copy.width = width * factor
        copy.height = height * factor
        let centre = rotated(sign.x * copy.width / 2, sign.y * copy.height / 2, by: rotation)
        copy.x = anchor.x + centre.x - copy.width / 2
        copy.y = anchor.y + centre.y - copy.height / 2
        return copy
    }
}

extension Page {
    /// Topmost object at a point, on layers that are visible and unlocked.
    public func object(atX x: Double, y: Double) -> CanvasObject? {
        for layer in layers.reversed() where layer.isVisible && !layer.isLocked {
            if let object = layer.objects.last(where: { $0.contains(x: x, y: y) }) { return object }
        }
        return nil
    }

    public func object(_ id: UUID) -> CanvasObject? { layers.lazy.flatMap(\.objects).first { $0.id == id } }

    public mutating func updateObject(_ id: UUID, _ change: (inout CanvasObject) -> Void) {
        for layer in layers.indices {
            if let index = layers[layer].objects.firstIndex(where: { $0.id == id }) { change(&layers[layer].objects[index]) }
        }
    }

    public mutating func deleteObject(_ id: UUID) {
        for layer in layers.indices { layers[layer].objects.removeAll { $0.id == id } }
    }

    /// Adds a copy, slightly offset, right above the original. Returns its id.
    public mutating func duplicateObject(_ id: UUID) -> UUID? {
        for layer in layers.indices {
            guard let index = layers[layer].objects.firstIndex(where: { $0.id == id }) else { continue }
            let copy = layers[layer].objects[index].moved(dx: 16, dy: 16, on: size).withFreshIDs()
            layers[layer].objects.insert(copy, at: index + 1)
            return copy.id
        }
        return nil
    }
}

/// A question, figure or table cut out of a PDF. The cut-out is a small PDF asset of its own, so it
/// stays sharp and independent of the source, which is recorded for the way back.
public struct PDFClip: Hashable, Sendable {
    public static let objectType = "pdfClip"

    public var assetID: UUID
    public var sourceNotebookID: UUID
    public var sourcePageID: UUID
    public var sourceTitle: String
    /// Counted from 1, as shown to the user when the clip was made.
    public var sourcePageNumber: Int

    public init(assetID: UUID, sourceNotebookID: UUID, sourcePageID: UUID, sourceTitle: String, sourcePageNumber: Int) {
        self.assetID = assetID
        self.sourceNotebookID = sourceNotebookID
        self.sourcePageID = sourcePageID
        self.sourceTitle = sourceTitle
        self.sourcePageNumber = sourcePageNumber
    }

    /// Nil for objects of other types and incomplete payloads.
    public init?(_ object: CanvasObject) {
        guard object.type == Self.objectType,
              case .string(let asset)? = object.payload["assetID"], let assetID = UUID(uuidString: asset),
              case .string(let notebook)? = object.payload["sourceNotebookID"], let sourceNotebookID = UUID(uuidString: notebook),
              case .string(let page)? = object.payload["sourcePageID"], let sourcePageID = UUID(uuidString: page),
              case .string(let title)? = object.payload["sourceTitle"],
              let number = object.payload["sourcePageNumber"]?.intValue else { return nil }
        self.init(
            assetID: assetID, sourceNotebookID: sourceNotebookID, sourcePageID: sourcePageID, sourceTitle: title,
            sourcePageNumber: number)
    }

    var payload: JSONValue {
        .object([
            "assetID": .string(assetID.uuidString), "sourceNotebookID": .string(sourceNotebookID.uuidString),
            "sourcePageID": .string(sourcePageID.uuidString), "sourceTitle": .string(sourceTitle),
            "sourcePageNumber": .integer(Int64(sourcePageNumber)),
        ])
    }
}

extension NotebookDocument {
    /// The imported PDFs this notebook annotates. Clips and templates are PDF assets too, but not its
    /// subject.
    public var sourcePDFs: [AssetRecord] {
        let shown = Set(pages.compactMap(\.background.pdfAssetID))
        return assets.filter { shown.contains($0.id) && $0.isTemplate != true }
    }

    public var sourcePDF: AssetRecord? { sourcePDFs.first }

    /// Adds a page with the clip at the top and room for the solution below it.
    /// - Parameters:
    ///   - size: natural size of the clip in points
    ///   - index: position of the new page; nil appends it
    /// - Returns: index of the new page
    @discardableResult
    public mutating func insertPage(
        with clip: PDFClip, asset: AssetRecord, size: PageSize, at index: Int? = nil, addsBlankPage: Bool = false
    ) -> Int {
        let margin = 36.0
        assets.append(asset)
        let index = min(max(index ?? pages.count, 0), pages.count)
        let page = insertBlankPage(at: index)
        // Original size, unless that would leave no room to write.
        let scale = min(1, (page.size.width - 2 * margin) / size.width, page.size.height * 0.6 / size.height)
        let object = CanvasObject(
            type: PDFClip.objectType, x: margin, y: margin, width: size.width * scale, height: size.height * scale,
            payload: clip.payload)
        updatePage(page.id) { $0.layers[0].objects.append(object) }
        if addsBlankPage { insertBlankPage(at: index + 1) }
        return index
    }
}
