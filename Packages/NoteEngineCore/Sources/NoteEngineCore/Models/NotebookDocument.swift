import Foundation

/// Page structure of a notebook. Ink lives in separate files, so this stays small even for
/// notebooks with hundreds of pages. All edits are pure value operations.
public struct NotebookDocument: Hashable, Sendable, Codable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var pages: [Page]
    public var assets: [AssetRecord]
    /// Applied to newly added pages.
    public var defaultPaper: Paper
    public var defaultPageSize: PageSize
    /// Set when new pages use a custom template instead of `defaultPaper`.
    public var defaultBackground: PageBackground?

    public init(pages: [Page], assets: [AssetRecord] = [], defaultPaper: Paper, defaultPageSize: PageSize) {
        self.schemaVersion = Self.currentSchemaVersion
        self.pages = pages
        self.assets = assets
        self.defaultPaper = defaultPaper
        self.defaultPageSize = defaultPageSize
    }

    public func pageIndex(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }

    public func page(containingLayer layerID: UUID) -> Page? {
        pages.first { page in page.layers.contains { $0.id == layerID } }
    }

    public var layerIDs: Set<UUID> { Set(pages.flatMap { $0.layers.map(\.id) }) }

    /// Whiteboards consist of one huge page, or several.
    public var isBoard: Bool { pages[0].size.isBoard }

    // MARK: Page operations

    /// Inserts pages prepared by `WorkspaceStore.preparePages`, or pages of an added PDF.
    public mutating func insert(_ newPages: [Page], assets newAssets: [AssetRecord], at index: Int) {
        assets += newAssets.filter { asset in !assets.contains { $0.id == asset.id } }
        pages.insert(contentsOf: newPages, at: min(max(index, 0), pages.count))
    }

    /// Inserts a blank page using the notebook defaults and returns it.
    @discardableResult
    public mutating func insertBlankPage(at index: Int, size: PageSize? = nil) -> Page {
        let size = size ?? defaultPageSize
        // A template made for another format would be distorted.
        let background = size == defaultPageSize ? defaultBackground : nil
        let page = Page(size: size, background: background ?? .paper(defaultPaper))
        pages.insert(page, at: min(max(index, 0), pages.count))
        return page
    }

    /// Removes pages. A notebook never becomes empty: removing every page leaves one blank page.
    public mutating func deletePages(_ ids: Set<UUID>) {
        pages.removeAll { ids.contains($0.id) }
        if pages.isEmpty { insertBlankPage(at: 0) }
    }

    /// Moves a page so that it ends up at `destination` in the resulting order.
    public mutating func movePage(_ id: UUID, to destination: Int) {
        guard let source = pageIndex(of: id) else { return }
        let page = pages.remove(at: source)
        pages.insert(page, at: min(max(destination, 0), pages.count))
    }

    /// Inserts a copy with fresh ids after the original. The returned pairs tell the caller which
    /// layer ink to copy (`source` → `copy`).
    public mutating func duplicatePage(_ id: UUID) -> (page: Page, layers: [LayerCopy])? {
        guard let index = pageIndex(of: id) else { return nil }
        var (copy, layers) = pages[index].copyWithFreshIDs()
        copy.bookmark = nil // Otherwise the bookmark list would show the same entry twice.
        pages.insert(copy, at: index + 1)
        return (copy, layers)
    }

    /// Rotates the page frame and PDF background clockwise by 90°. The caller must rotate ink with
    /// `PageRotation.clockwise(pageSize:)`, using the size the page had before.
    public mutating func rotatePageClockwise(_ id: UUID) {
        guard let index = pageIndex(of: id) else { return }
        let old = pages[index].size
        pages[index].size = old.swapped
        if case .pdf(let assetID, let pageIndex, let rotation) = pages[index].background {
            pages[index].background = .pdf(assetID: assetID, pageIndex: pageIndex, rotation: (rotation + 90) % 360)
        }
        for layer in pages[index].layers.indices {
            for object in pages[index].layers[layer].objects.indices {
                pages[index].layers[layer].objects[object].rotateClockwise(inPageOfHeight: old.height)
            }
        }
    }
}

public struct LayerCopy: Hashable, Sendable {
    public let source: UUID
    public let copy: UUID
}

/// Affine transform for rotating page content clockwise by 90° in a top-left-origin space:
/// `(x, y) → (height − y, x)`.
public struct PageRotation: Hashable, Sendable {
    public let a, b, c, d, tx, ty: Double

    public static func clockwise(pageSize: PageSize) -> PageRotation {
        PageRotation(a: 0, b: 1, c: -1, d: 0, tx: pageSize.height, ty: 0)
    }

    public func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        (a * x + c * y + tx, b * x + d * y + ty)
    }
}

extension Page {
    func copyWithFreshIDs() -> (page: Page, layers: [LayerCopy]) {
        var copy = self
        var pairs: [LayerCopy] = []
        copy.id = UUID()
        for index in copy.layers.indices {
            let source = copy.layers[index].id
            let fresh = UUID()
            copy.layers[index].id = fresh
            pairs.append(LayerCopy(source: source, copy: fresh))
            if activeLayerID == source { copy.activeLayerID = fresh }
            for object in copy.layers[index].objects.indices {
                copy.layers[index].objects[object] = copy.layers[index].objects[object].withFreshIDs()
            }
        }
        return (copy, pairs)
    }
}

extension CanvasObject {
    /// The object keeps its own width/height and turns about its centre.
    mutating func rotateClockwise(inPageOfHeight pageHeight: Double) {
        let centerX = x + width / 2, centerY = y + height / 2
        x = (pageHeight - centerY) - width / 2
        y = centerX - height / 2
        rotation = (rotation + 90).truncatingRemainder(dividingBy: 360)
    }
}
