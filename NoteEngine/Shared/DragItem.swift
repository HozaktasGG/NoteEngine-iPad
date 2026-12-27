import Foundation

/// Identifies in-app drags. Travels as a string, which every drop destination can accept.
enum DragItem: Equatable {
    case notebook(UUID)
    case folder(UUID)
    case page(UUID)

    private static let prefix = "noteengine"

    init?(_ string: String) {
        let parts = string.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == Self.prefix, let id = UUID(uuidString: parts[2]) else { return nil }
        switch parts[1] {
        case "notebook": self = .notebook(id)
        case "folder": self = .folder(id)
        case "page": self = .page(id)
        default: return nil
        }
    }

    var string: String {
        switch self {
        case .notebook(let id): "\(Self.prefix):notebook:\(id.uuidString)"
        case .folder(let id): "\(Self.prefix):folder:\(id.uuidString)"
        case .page(let id): "\(Self.prefix):page:\(id.uuidString)"
        }
    }
}
