import NoteEngineCore
import PencilKit
import UIKit

/// Selected content of one page. Strokes have no identity in PencilKit, so they are named by their
/// position in the layer's drawing. A selection is valid only until that drawing changes otherwise.
struct PageSelection: Equatable {
    let pageID: UUID
    var strokes: [UUID: IndexSet] = [:]
    var objects: Set<UUID> = []

    var isEmpty: Bool { objects.isEmpty && strokes.values.allSatisfy(\.isEmpty) }
    var hasInk: Bool { strokes.values.contains { !$0.isEmpty } }
    /// The object, if nothing else is selected.
    var singleObject: UUID? { !hasInk && objects.count == 1 ? objects.first : nil }
}

/// Selection as a function: takes a page and its ink, returns changed copies. Saving, undo and the
/// screen are up to the caller.
struct SelectionEngine {
    var page: Page
    /// Ink of the visible layers.
    var drawings: [UUID: PKDrawing]
    private(set) var changedLayers: Set<UUID> = []

    init(page: Page, drawings: [UUID: PKDrawing]) {
        self.page = page
        self.drawings = drawings
    }

    var changedInk: [UUID: PKDrawing] { drawings.filter { changedLayers.contains($0.key) } }

    // MARK: Selecting

    func selectableLayers(_ filter: SelectionFilter) -> [Layer] {
        page.layers.filter { $0.isVisible && !$0.isLocked && (filter.includesAllLayers || $0.id == page.activeLayerID) }
    }

    func select(inside polygon: [CGPoint], _ filter: SelectionFilter) -> PageSelection {
        var result = PageSelection(pageID: page.id)
        guard let first = polygon.first else { return result }
        let area = polygon.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        for layer in selectableLayers(filter) {
            if filter.includesObjects {
                for object in layer.objects {
                    let centre = CGPoint(x: object.x + object.width / 2, y: object.y + object.height / 2)
                    if SelectionGeometry.isMostlyInside(object.corners + [centre], polygon) { result.objects.insert(object.id) }
                }
            }
            guard filter.includesInk, let strokes = drawings[layer.id]?.strokes else { continue }
            let matching = strokes.indices.filter { index in
                let stroke = strokes[index]
                return stroke.renderBounds.intersects(area) && Self.matches(stroke, filter.inkColor)
                    && SelectionGeometry.isMostlyInside(Self.points(of: stroke), polygon)
            }
            if !matching.isEmpty { result.strokes[layer.id] = IndexSet(matching) }
        }
        return result
    }

    /// The topmost stroke or object at a point. Ink lies above the objects of its layer.
    func select(at point: CGPoint, tolerance: CGFloat, _ filter: SelectionFilter) -> PageSelection? {
        var result = PageSelection(pageID: page.id)
        for layer in selectableLayers(filter).reversed() {
            if filter.includesInk, let strokes = drawings[layer.id]?.strokes,
               let index = strokes.indices.last(where: { index in
                   let stroke = strokes[index]
                   return stroke.renderBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) && Self.matches(stroke, filter.inkColor)
                       && Self.distance(from: point, to: Self.points(of: stroke)) <= tolerance
               }) {
                result.strokes[layer.id] = IndexSet(integer: index)
                return result
            }
            if filter.includesObjects, let object = layer.objects.last(where: { $0.contains(x: point.x, y: point.y) }) {
                result.objects = [object.id]
                return result
            }
        }
        return nil
    }

    static func points(of stroke: PKStroke) -> [CGPoint] { stroke.path.map { $0.location.applying(stroke.transform) } }

    private static func distance(from point: CGPoint, to line: [CGPoint]) -> CGFloat {
        guard let first = line.first else { return .infinity }
        var best = hypot(first.x - point.x, first.y - point.y)
        for (a, b) in zip(line, line.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
            let t = length == 0 ? 0 : min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / length, 0), 1)
            best = min(best, hypot(a.x + t * dx - point.x, a.y + t * dy - point.y))
        }
        return best
    }

    /// Ink colour without its opacity, as chosen in the toolbar.
    static func color(of stroke: PKStroke) -> HexColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        stroke.ink.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        return HexColor(red: byte(red), green: byte(green), blue: byte(blue))
    }

    private static func matches(_ stroke: PKStroke, _ color: HexColor?) -> Bool {
        guard let color else { return true }
        let own = self.color(of: stroke)
        func isNear(_ a: UInt8, _ b: UInt8) -> Bool { abs(Int(a) - Int(b)) <= 3 } // Colour spaces round.
        return isNear(own.red, color.red) && isNear(own.green, color.green) && isNear(own.blue, color.blue)
    }

    /// Different ink colours, most used first.
    static func colors(in drawings: some Sequence<PKDrawing>) -> [HexColor] {
        var counts: [HexColor: Int] = [:]
        for drawing in drawings { for stroke in drawing.strokes { counts[color(of: stroke), default: 0] += 1 } }
        return counts.sorted { $0.value == $1.value ? $0.key.hexString < $1.key.hexString : $0.value > $1.value }.map(\.key)
    }

    // MARK: Reading a selection

    func objects(in selection: PageSelection) -> [CanvasObject] {
        page.layers.flatMap(\.objects).filter { selection.objects.contains($0.id) }
    }

    /// Selected ink, back to front.
    func ink(in selection: PageSelection) -> PKDrawing {
        PKDrawing(strokes: page.layers.flatMap { layer in
            (selection.strokes[layer.id] ?? []).compactMap { index in
                drawings[layer.id].flatMap { $0.strokes.indices.contains(index) ? $0.strokes[index] : nil }
            }
        })
    }

    func bounds(of selection: PageSelection) -> CGRect? {
        let objects = objects(in: selection).reduce(CGRect.null) { $0.union($1.boundingBox) }
        let ink = ink(in: selection)
        let all = ink.strokes.isEmpty ? objects : objects.union(ink.bounds)
        return all.isNull || all.isEmpty ? nil : all
    }

    // MARK: Changing

    private mutating func mapStrokes(_ selection: PageSelection, _ change: (PKStroke) -> PKStroke) {
        for (layer, indices) in selection.strokes {
            guard var strokes = drawings[layer]?.strokes else { continue }
            for index in indices where strokes.indices.contains(index) { strokes[index] = change(strokes[index]) }
            drawings[layer] = PKDrawing(strokes: strokes)
            changedLayers.insert(layer)
        }
    }

    /// Fits the selection from one frame into another: moves it, scales it, or both.
    mutating func move(_ selection: PageSelection, from old: CGRect, to new: CGRect) {
        let factor = new.width / old.width
        let transform = CGAffineTransform(translationX: -old.minX, y: -old.minY)
            .concatenating(CGAffineTransform(scaleX: factor, y: factor))
            .concatenating(CGAffineTransform(translationX: new.minX, y: new.minY))
        mapStrokes(selection) { stroke in
            var copy = stroke
            copy.transform = stroke.transform.concatenating(transform)
            return copy
        }
        for id in selection.objects {
            page.updateObject(id) { object in
                object = object.scaled(by: factor, about: old.origin)
                object.x += new.minX - old.minX
                object.y += new.minY - old.minY
            }
        }
    }

    mutating func recolor(_ selection: PageSelection, _ color: HexColor) {
        mapStrokes(selection) { stroke in
            var copy = stroke
            // A highlighter stays translucent.
            copy.ink = PKInk(stroke.ink.inkType, color: UIColor(color).withAlphaComponent(stroke.ink.color.cgColor.alpha))
            return copy
        }
    }

    mutating func delete(_ selection: PageSelection) {
        for (layer, indices) in selection.strokes {
            guard let strokes = drawings[layer]?.strokes else { continue }
            drawings[layer] = PKDrawing(strokes: strokes.indices.filter { !indices.contains($0) }.map { strokes[$0] })
            changedLayers.insert(layer)
        }
        for id in selection.objects { page.deleteObject(id) }
    }

    /// Adds content on top of a layer and returns it selected.
    mutating func add(_ ink: PKDrawing, _ objects: [CanvasObject], to layer: UUID) -> PageSelection {
        var result = PageSelection(pageID: page.id, objects: Set(objects.map(\.id)))
        if let index = page.layerIndex(of: layer) { page.layers[index].objects += objects }
        if !ink.strokes.isEmpty {
            let strokes = drawings[layer]?.strokes ?? []
            drawings[layer] = PKDrawing(strokes: strokes + ink.strokes)
            changedLayers.insert(layer)
            result.strokes[layer] = IndexSet(strokes.count..<(strokes.count + ink.strokes.count))
        }
        return result
    }

    /// Every part is copied within its own layer.
    mutating func duplicate(_ selection: PageSelection, offset: CGFloat) -> PageSelection {
        var result = PageSelection(pageID: page.id)
        for layer in page.layers {
            let part = PageSelection(
                pageID: page.id, strokes: selection.strokes.filter { $0.key == layer.id },
                objects: selection.objects.intersection(layer.objects.map(\.id)))
            guard !part.isEmpty else { continue }
            let copies = objects(in: part).map { $0.moved(dx: offset, dy: offset, on: page.size).withFreshIDs() }
            let ink = ink(in: part).transformed(using: CGAffineTransform(translationX: offset, y: offset))
            let added = add(ink, copies, to: layer.id)
            result.strokes.merge(added.strokes) { $1 }
            result.objects.formUnion(added.objects)
        }
        return result
    }

    mutating func move(_ selection: PageSelection, toLayer target: UUID) -> PageSelection {
        let ink = ink(in: selection), objects = objects(in: selection)
        delete(selection)
        return add(ink, objects, to: target)
    }

    /// Moves objects so that they line up. Selected ink counts as one item.
    mutating func arrange(_ selection: PageSelection, _ offsets: ([CGRect]) -> [CGSize]) {
        let objects = objects(in: selection), ink = ink(in: selection)
        let frames = objects.map(\.boundingBox) + (ink.strokes.isEmpty ? [] : [ink.bounds])
        for (index, offset) in offsets(frames).enumerated() {
            if index < objects.count {
                page.updateObject(objects[index].id) { object in
                    object.x += offset.width
                    object.y += offset.height
                }
            } else {
                mapStrokes(selection) { stroke in
                    var copy = stroke
                    copy.transform = stroke.transform.concatenating(CGAffineTransform(translationX: offset.width, y: offset.height))
                    return copy
                }
            }
        }
    }

    // MARK: Groups

    /// Ink of a selection relative to the frame of its future group, to be stored as an asset.
    func groupInk(_ selection: PageSelection, in frame: CGRect) -> PKDrawing {
        ink(in: selection).transformed(using: CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
    }

    /// Replaces the selection by a group on the topmost layer involved.
    mutating func group(_ selection: PageSelection, in frame: CGRect, inkAssetID: UUID?) -> PageSelection? {
        let ids = selection.objects
        guard let layer = page.layers.last(where: { layer in
            !(selection.strokes[layer.id] ?? []).isEmpty || layer.objects.contains { ids.contains($0.id) }
        }) else { return nil }
        let children = objects(in: selection).map { object -> CanvasObject in
            var child = object
            child.x -= frame.minX
            child.y -= frame.minY
            return child
        }
        let group = ObjectGroup(width: frame.width, height: frame.height, children: children, inkAssetID: inkAssetID)
        delete(selection)
        return add(PKDrawing(), [CanvasObject(
            type: ObjectGroup.objectType, x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, payload: group.payload)], to: layer.id)
    }

    /// Puts the content of a group back on the page as it looks now, including size and rotation.
    mutating func ungroup(_ id: UUID, ink: PKDrawing?) -> PageSelection? {
        guard let object = page.object(id), let group = ObjectGroup(object),
              let layer = page.layers.first(where: { $0.objects.contains { $0.id == id } }) else { return nil }
        let factor = object.width / group.width
        let centre = CGPoint(x: object.x + object.width / 2, y: object.y + object.height / 2)
        let transform = CGAffineTransform(translationX: -group.width / 2, y: -group.height / 2)
            .concatenating(CGAffineTransform(scaleX: factor, y: factor))
            .concatenating(CGAffineTransform(rotationAngle: object.rotation * .pi / 180))
            .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y))
        let children = group.children.map { child -> CanvasObject in
            var placed = child
            let middle = CGPoint(x: child.x + child.width / 2, y: child.y + child.height / 2).applying(transform)
            placed.width *= factor
            placed.height *= factor
            placed.x = middle.x - placed.width / 2
            placed.y = middle.y - placed.height / 2
            placed.rotation = (child.rotation + object.rotation).truncatingRemainder(dividingBy: 360)
            return placed
        }
        page.deleteObject(id)
        return add(ink?.transformed(using: transform) ?? PKDrawing(), children, to: layer.id)
    }
}
