import CoreGraphics
import Foundation
import NoteEngineCore
import os

/// A read-only PDF used as page background. `CGPDFDocument` is not documented as thread-safe, so
/// all drawing goes through a lock; tiles and thumbnails render on background threads.
final class PDFSource: @unchecked Sendable {
    private let document: CGPDFDocument
    private let lock = NSLock()

    /// Fails for unreadable files and for PDFs that need a password.
    init?(url: URL) {
        guard let document = CGPDFDocument(url as CFURL) else { return nil }
        if document.isEncrypted, !document.isUnlocked, !document.unlockWithPassword("") { return nil }
        guard document.numberOfPages > 0 else { return nil }
        self.document = document
    }

    /// Displayed size of every page: the crop box with the page's own rotation applied.
    var pageSizes: [PageSize] {
        lock.withLock {
            (1...document.numberOfPages).map { number in
                guard let page = document.page(at: number) else { return .a4 }
                let box = page.getBoxRect(.cropBox)
                let size = PageSize(width: Double(box.width), height: Double(box.height))
                guard size.isValid else { return .a4 }
                return page.rotationAngle % 180 == 0 ? size : size.swapped
            }
        }
    }

    /// Draws a page into `size` in a context whose origin is top-left.
    /// - Parameter rotation: extra clockwise rotation in degrees.
    func draw(pageIndex: Int, rotation: Int, size: PageSize, in context: CGContext) {
        lock.withLock {
            guard let page = document.page(at: pageIndex + 1) else { return }
            let target = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            context.saveGState()
            context.translateBy(x: 0, y: target.height)
            context.scaleBy(x: 1, y: -1)
            context.concatenate(
                page.getDrawingTransform(.cropBox, rect: target, rotate: Int32(rotation), preserveAspectRatio: true))
            context.clip(to: page.getBoxRect(.cropBox))
            context.interpolationQuality = .high
            context.drawPDFPage(page)
            context.restoreGState()
        }
    }
}

/// Keeps recently used PDFs open. Opening is cheap; parsing the same file for every tile is not.
final class PDFSourceCache: @unchecked Sendable {
    static let shared = PDFSourceCache()
    private let cache = NSCache<NSURL, PDFSource>()

    private init() { cache.countLimit = 6 }

    func source(for url: URL) -> PDFSource? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        guard let source = PDFSource(url: url) else {
            Log.rendering.error("Cannot open PDF asset \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        cache.setObject(source, forKey: url as NSURL)
        return source
    }
}
