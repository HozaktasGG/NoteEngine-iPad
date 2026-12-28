import os
import PDFKit
import UIKit

/// Highlights, comments, stamps and form entries that are already in a PDF. Core Graphics draws page
/// content only, so they are drawn once by PDFKit into a second, transparent PDF, which then lies on
/// top of the pages.
///
/// Page tiles are drawn on several threads and again at every zoom step. Doing this once keeps that
/// fast, and PDFKit, which is not documented as thread-safe, on a single queue.
final class PDFAnnotationOverlay: @unchecked Sendable {
    /// Posted on the main thread with the file's URL as object, if the file has annotations.
    static let didLoad = Notification.Name("PDFAnnotationOverlayDidLoad")

    private static let queue = DispatchQueue(label: "pdf-annotations", qos: .userInitiated)

    private let url: URL
    private let lock = NSLock()
    private var isLoading = false
    private var isLoaded = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var overlay: CGPDFDocument?
    /// Page of the source PDF → its pages in the overlay. Highlights have a page of their own, because
    /// they must tint the text below them instead of covering it.
    private var entries: [Int: [Entry]] = [:]

    private struct Entry {
        let number: Int
        let isHighlight: Bool
    }

    /// Overlays outlive `PDFSource`, which is dropped when memory gets tight. Preparing one again would
    /// redraw pages that already show it. Files never change, so an overlay never gets outdated.
    private static let known = OSAllocatedUnfairLock(initialState: [URL: PDFAnnotationOverlay]())

    static func shared(for url: URL) -> PDFAnnotationOverlay {
        known.withLock { overlays in
            if let overlay = overlays[url] { return overlay }
            let overlay = PDFAnnotationOverlay(url: url)
            overlays[url] = overlay
            return overlay
        }
    }

    private init(url: URL) { self.url = url }

    /// Back to front.
    func pages(at index: Int) -> [(page: CGPDFPage, isHighlight: Bool)] {
        lock.withLock {
            (entries[index] ?? []).compactMap { entry in overlay?.page(at: entry.number).map { ($0, entry.isHighlight) } }
        }
    }

    func load() {
        let isFirst = lock.withLock {
            defer { isLoading = true }
            return !isLoading
        }
        guard isFirst else { return }
        Self.queue.async { [self] in
            let (data, entries) = Self.render(url)
            let waiting = lock.withLock {
                overlay = data.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap { CGPDFDocument($0) }
                self.entries = entries
                isLoaded = true
                defer { self.waiting = [] }
                return self.waiting
            }
            waiting.forEach { $0.resume() }
            if data != nil {
                DispatchQueue.main.async { [url] in NotificationCenter.default.post(name: Self.didLoad, object: url) }
            }
        }
    }

    func ready() async {
        load()
        await withCheckedContinuation { continuation in
            let isLoaded = lock.withLock {
                if !self.isLoaded { waiting.append(continuation) }
                return self.isLoaded
            }
            if isLoaded { continuation.resume() }
        }
    }

    private static func render(_ url: URL) -> (data: Data?, entries: [Int: [Entry]]) {
        let annotated = pagesWithAnnotations(url)
        guard !annotated.isEmpty, let document = PDFDocument(url: url) else { return (nil, [:]) }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            return (nil, [:])
        }
        var entries: [Int: [Entry]] = [:]
        var count = 0
        for index in annotated {
            autoreleasepool {
                // Links and closed pop-up notes have no appearance of their own.
                guard let page = document.page(at: index) else { return }
                let visible = page.annotations.filter { $0.shouldDisplay && $0.type != "Link" && $0.type != "Popup" }
                guard !visible.isEmpty else { return }
                var box = CGRect(origin: .zero, size: page.bounds(for: .cropBox).size)
                if page.rotation % 180 != 0 { box.size = CGSize(width: box.height, height: box.width) }
                for isHighlight in [true, false] {
                    let group = visible.filter { ($0.type == "Highlight") == isHighlight }
                    guard !group.isEmpty else { continue }
                    context.beginPage(mediaBox: &box)
                    UIGraphicsPushContext(context)
                    for annotation in group {
                        context.saveGState()
                        // PDFKit applies the crop offset and rotation of the page itself.
                        annotation.draw(with: .cropBox, in: context)
                        context.restoreGState()
                    }
                    UIGraphicsPopContext()
                    context.endPage()
                    count += 1
                    entries[index, default: []].append(Entry(number: count, isHighlight: isHighlight))
                }
            }
        }
        context.closePDF()
        return entries.isEmpty ? (nil, [:]) : (data as Data, entries)
    }

    /// Most PDFs have none. Finding that out does not need PDFKit.
    private static func pagesWithAnnotations(_ url: URL) -> [Int] {
        guard let document = CGPDFDocument(url as CFURL), document.numberOfPages > 0 else { return [] }
        return (0..<document.numberOfPages).filter { index in
            var entries: CGPDFArrayRef?
            guard let dictionary = document.page(at: index + 1)?.dictionary,
                  CGPDFDictionaryGetArray(dictionary, "Annots", &entries), let entries else { return false }
            return CGPDFArrayGetCount(entries) > 0
        }
    }
}
