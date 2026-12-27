import CoreGraphics
import Foundation
import NoteEngineCore
import os
import PDFKit
import UIKit

/// A read-only PDF used as page background. `CGPDFDocument` is not documented as thread-safe, so
/// all drawing goes through a lock; tiles and thumbnails render on background threads.
final class PDFSource: @unchecked Sendable {
    private let document: CGPDFDocument
    private let url: URL
    /// PDFKit's view of the same file, needed only for pages with annotations.
    private lazy var annotatedDocument = PDFDocument(url: url)
    private let lock = NSLock()

    /// Fails for unreadable files and for PDFs that need a password.
    init?(url: URL) {
        guard let document = CGPDFDocument(url as CFURL) else { return nil }
        if document.isEncrypted, !document.isUnlocked, !document.unlockWithPassword("") { return nil }
        guard document.numberOfPages > 0 else { return nil }
        self.document = document
        self.url = url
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
            context.concatenate(Self.transform(of: page, rotation: rotation, into: target))
            context.clip(to: page.getBoxRect(.cropBox))
            context.interpolationQuality = .high
            context.drawPDFPage(page)
            drawAnnotations(of: page, at: pageIndex, in: context)
            context.restoreGState()
        }
    }

    /// Core Graphics draws page content only. Highlights, comments, stamps and form entries that are
    /// already in the file come from PDFKit. Links and closed pop-up notes have no appearance.
    private func drawAnnotations(of page: CGPDFPage, at index: Int, in context: CGContext) {
        var entries: CGPDFArrayRef?
        guard let dictionary = page.dictionary, CGPDFDictionaryGetArray(dictionary, "Annots", &entries),
              let entries, CGPDFArrayGetCount(entries) > 0,
              let annotated = annotatedDocument?.page(at: index) else { return }
        let annotations = annotated.annotations
        context.saveGState()
        // PDFKit applies the page's own crop offset and rotation itself; take ours back out first.
        context.concatenate(annotated.transform(for: .cropBox).inverted())
        UIGraphicsPushContext(context)
        for annotation in annotations where annotation.shouldDisplay && annotation.type != "Link" && annotation.type != "Popup" {
            context.saveGState()
            annotation.draw(with: .cropBox, in: context)
            context.restoreGState()
        }
        UIGraphicsPopContext()
        context.restoreGState()
    }

    /// Converts an area from the PDF's own coordinates to the displayed page with its origin top-left.
    func displayedRect(_ rect: CGRect, pageIndex: Int, rotation: Int, size: PageSize) -> CGRect? {
        lock.withLock {
            guard let page = document.page(at: pageIndex + 1) else { return nil }
            let target = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            let flipped = rect.applying(Self.transform(of: page, rotation: rotation, into: target))
            return CGRect(x: flipped.minX, y: target.height - flipped.maxY, width: flipped.width, height: flipped.height)
        }
    }

    private static func transform(of page: CGPDFPage, rotation: Int, into target: CGRect) -> CGAffineTransform {
        page.getDrawingTransform(.cropBox, rect: target, rotate: Int32(rotation), preserveAspectRatio: true)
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
