import Foundation

/// Layer operations. All are pure value edits; callers move the ink files or drawings they name.
extension Page {
    public func layerIndex(of id: UUID) -> Int? { layers.firstIndex { $0.id == id } }

    /// Adds an empty layer above the active one and makes it active.
    @discardableResult
    public mutating func addLayer(name: String) -> Layer {
        let layer = Layer(name: name)
        layers.insert(layer, at: (layerIndex(of: activeLayerID) ?? layers.count - 1) + 1)
        activeLayerID = layer.id
        return layer
    }

    /// Removes a layer. The last remaining layer cannot be removed.
    @discardableResult
    public mutating func deleteLayer(_ id: UUID) -> Bool {
        guard layers.count > 1, let index = layerIndex(of: id) else { return false }
        layers.remove(at: index)
        if activeLayerID == id { activeLayerID = layers[max(index - 1, 0)].id }
        return true
    }

    /// Moves a layer so that it ends up at `destination`, counted from the back.
    public mutating func moveLayer(_ id: UUID, to destination: Int) {
        guard let index = layerIndex(of: id) else { return }
        let layer = layers.remove(at: index)
        layers.insert(layer, at: min(max(destination, 0), layers.count))
    }

    /// Inserts a copy above the original and makes it active. The caller copies the ink.
    public mutating func duplicateLayer(_ id: UUID) -> LayerCopy? {
        guard let index = layerIndex(of: id) else { return nil }
        var copy = layers[index]
        copy.id = UUID()
        copy.name += " copy"
        for object in copy.objects.indices { copy.objects[object].id = UUID() }
        layers.insert(copy, at: index + 1)
        activeLayerID = copy.id
        return LayerCopy(source: id, copy: copy.id)
    }

    /// The layer that `id` would be merged into, or nil when merging would change how the page looks
    /// or touch protected content: both layers must be visible, unlocked and equally opaque.
    public func mergeTarget(for id: UUID) -> Layer? {
        guard let index = layerIndex(of: id), index > 0 else { return nil }
        let upper = layers[index], lower = layers[index - 1]
        let isCompatible = upper.isVisible && lower.isVisible && !upper.isLocked && !lower.isLocked
            && upper.opacity == lower.opacity
        return isCompatible ? lower : nil
    }

    /// Merges a layer into the one below. The caller appends the ink of `source` to that of `copy`.
    public mutating func mergeLayerDown(_ id: UUID) -> LayerCopy? {
        guard let target = mergeTarget(for: id), let index = layerIndex(of: id) else { return nil }
        layers[index - 1].objects += layers[index].objects
        layers.remove(at: index)
        activeLayerID = target.id
        return LayerCopy(source: id, copy: target.id)
    }

    /// First free name of the form "Layer 2", "Layer 3"…
    public var nextLayerName: String {
        let names = Set(layers.map(\.name))
        return ((layers.count + 1)...).lazy.map { "Layer \($0)" }.first { !names.contains($0) }!
    }
}

extension NotebookDocument {
    /// Edits one page in place. Does nothing when the page no longer exists.
    public mutating func updatePage(_ id: UUID, _ change: (inout Page) -> Void) {
        guard let index = pageIndex(of: id) else { return }
        change(&pages[index])
    }

    /// Position of the page that shows page `pdfPage` of an imported PDF.
    public func pageIndex(showing pdfPage: Int, of assetID: UUID) -> Int? {
        pages.firstIndex {
            if case .pdf(assetID, pdfPage, _) = $0.background { true } else { false }
        }
    }
}
