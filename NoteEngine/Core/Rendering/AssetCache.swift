import Foundation
import ImageIO
import NoteEngineCore
import PencilKit

/// Decoded pictures and grouped ink. Asset files never change, so the URL is the whole key.
final class AssetCache: @unchecked Sendable {
    static let shared = AssetCache()
    private let images = NSCache<NSURL, CGImage>()
    private let drawings = NSCache<NSURL, Box>()

    private final class Box { let drawing: PKDrawing; init(_ drawing: PKDrawing) { self.drawing = drawing } }

    private init() {
        images.totalCostLimit = 200_000_000
        drawings.countLimit = 200
    }

    func image(at url: URL) -> CGImage? {
        if let cached = images.object(forKey: url as NSURL) { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            Log.rendering.error("Cannot read picture \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        images.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        return image
    }

    func drawing(at url: URL) -> PKDrawing? {
        if let cached = drawings.object(forKey: url as NSURL) { return cached.drawing }
        guard let data = try? WorkspaceStore.readInkAsset(at: url), let drawing = try? PKDrawing(data: data) else {
            Log.rendering.error("Cannot read grouped ink \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        drawings.setObject(Box(drawing), forKey: url as NSURL)
        return drawing
    }
}
