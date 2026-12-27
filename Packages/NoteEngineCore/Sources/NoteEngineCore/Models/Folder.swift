import Foundation

public struct Folder: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var parentID: UUID?
    public var name: String
    public var color: HexColor
    /// SF Symbol name.
    public var icon: String
    public var isPinned: Bool
    public var isCollapsed: Bool

    public init(
        id: UUID = UUID(), parentID: UUID? = nil, name: String,
        color: HexColor = Folder.palette[0], icon: String = "folder.fill"
    ) {
        self.id = id
        self.parentID = parentID
        self.name = name
        self.color = color
        self.icon = icon
        self.isPinned = false
        self.isCollapsed = false
    }

    public static let palette: [HexColor] = [
        HexColor(rgb: 0x8B8CFF), HexColor(rgb: 0xF29BD4), HexColor(rgb: 0xF7D154), HexColor(rgb: 0x5FE0C8),
        HexColor(rgb: 0xC493FF), HexColor(rgb: 0xFF9F7A), HexColor(rgb: 0x648DFF), HexColor(rgb: 0xF06470),
        HexColor(rgb: 0x7CCB6B), HexColor(rgb: 0xA0A3B1),
    ]
}

/// The folder hierarchy. Sibling order is the order in `folders`, so there are no sort indices to
/// keep consistent.
public struct FolderTree: Hashable, Sendable {
    public private(set) var folders: [Folder]

    /// Repairs invalid input (duplicate ids, missing parents, cycles) instead of failing: a
    /// damaged hierarchy must never hide notebooks.
    public init(_ folders: [Folder] = []) {
        var seen = Set<UUID>()
        var result = folders.filter { seen.insert($0.id).inserted }
        let parents = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0.parentID) })
        for index in result.indices {
            guard let parent = result[index].parentID else { continue }
            var cursor: UUID? = parent
            var visited: Set<UUID> = [result[index].id]
            while let current = cursor {
                guard let next = parents[current], visited.insert(current).inserted else {
                    result[index].parentID = nil
                    break
                }
                cursor = next
            }
        }
        self.folders = result
    }

    public subscript(id: UUID) -> Folder? { folders.first { $0.id == id } }

    public func children(of parentID: UUID?) -> [Folder] { folders.filter { $0.parentID == parentID } }

    /// The folder itself and everything below it.
    public func subtree(of id: UUID) -> Set<UUID> {
        var result: Set<UUID> = [id]
        var queue = [id]
        while let next = queue.popLast() {
            for child in folders where child.parentID == next && result.insert(child.id).inserted {
                queue.append(child.id)
            }
        }
        return result
    }

    public struct Row: Identifiable, Hashable, Sendable {
        public let folder: Folder
        public let depth: Int
        public let hasChildren: Bool
        public var id: UUID { folder.id }

        public init(folder: Folder, depth: Int, hasChildren: Bool) {
            self.folder = folder
            self.depth = depth
            self.hasChildren = hasChildren
        }
    }

    /// Depth-first rows for display.
    public func rows(respectingCollapse: Bool = true) -> [Row] {
        let byParent = Dictionary(grouping: folders, by: \.parentID)
        var rows: [Row] = []
        func visit(_ parent: UUID?, depth: Int) {
            for folder in byParent[parent] ?? [] {
                let hasChildren = byParent[folder.id] != nil
                rows.append(Row(folder: folder, depth: depth, hasChildren: hasChildren))
                if !(respectingCollapse && folder.isCollapsed) { visit(folder.id, depth: depth + 1) }
            }
        }
        visit(nil, depth: 0)
        return rows
    }

    public mutating func add(_ folder: Folder) {
        guard self[folder.id] == nil else { return }
        folders.append(folder)
    }

    public mutating func update(_ id: UUID, _ change: (inout Folder) -> Void) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        var folder = folders[index]
        change(&folder)
        folder.id = id
        folder.parentID = folders[index].parentID // Re-parenting goes through `move`, which rejects cycles.
        folders[index] = folder
    }

    public func canMove(_ id: UUID, into parentID: UUID?) -> Bool {
        guard self[id] != nil else { return false }
        guard let parentID else { return true }
        return self[parentID] != nil && !subtree(of: id).contains(parentID)
    }

    /// Re-parents a folder, placing it last among its new siblings.
    @discardableResult
    public mutating func move(_ id: UUID, into parentID: UUID?) -> Bool {
        guard canMove(id, into: parentID), let index = folders.firstIndex(where: { $0.id == id }) else { return false }
        var folder = folders.remove(at: index)
        folder.parentID = parentID
        folders.append(folder)
        return true
    }

    public enum Edge: Sendable { case before, after }

    /// Places a folder next to `target`, adopting its parent.
    @discardableResult
    public mutating func move(_ id: UUID, _ edge: Edge, _ target: UUID) -> Bool {
        guard id != target, let parentID = self[target].map(\.parentID), canMove(id, into: parentID),
              let source = folders.firstIndex(where: { $0.id == id }) else { return false }
        var folder = folders.remove(at: source)
        folder.parentID = parentID
        guard let anchor = folders.firstIndex(where: { $0.id == target }) else { return false }
        folders.insert(folder, at: edge == .before ? anchor : anchor + 1)
        return true
    }

    /// Removes a folder and its subfolders; returns every removed id.
    @discardableResult
    public mutating func remove(_ id: UUID) -> Set<UUID> {
        let removed = subtree(of: id)
        folders.removeAll { removed.contains($0.id) }
        return removed
    }
}
