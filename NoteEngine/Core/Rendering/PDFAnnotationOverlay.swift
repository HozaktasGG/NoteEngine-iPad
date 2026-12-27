import PDFKit
import UIKit

/// Highlights, comments, stamps and form entries that are already in a PDF. Core Graphics draws page
/// content only, so they are drawn once by PDFKit into a second, transparent PDF, which then lies on
/// top of the pages.
///
/// PDFKit must stay out of page drawing itself: its calls wait for each other, and extracting the
/// text of a new PDF can keep it busy for many seconds. The main thread would wait with the tiles.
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
    /// Page of the source PDF → page number in the overlay.
    private var numbers: [Int: Int] = [:]

    init(url: URL) { self.url = url }

    func page(at index: Int) -> CGPDFPage? {
        lock.withLock { numbers[index].flatMap { overlay?.page(at: $0) } }
    }

    func load() {
        let isFirst = lock.withLock {
            defer { isLoading = true }
            return !isLoading
        }
        guard isFirst else { return }
        Self.queue.async { [self] in
            let (data, numbers) = Self.render(url)
            let waiting = lock.withLock {
                overlay = data.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap { CGPDFDocument($0) }
                self.numbers = numbers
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

    private static func render(_ url: URL) -> (data: Data?, numbers: [Int: Int]) {
        let annotated = pagesWithAnnotations(url)
        guard !annotated.isEmpty, let document = PDFDocument(url: url) else { return (nil, [:]) }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            return (nil, [:])
        }
        var numbers: [Int: Int] = [:]
        for index in annotated {
            autoreleasepool {
                // Links and closed pop-up notes have no appearance of their own.
                guard let page = document.page(at: index) else { return }
                let visible = page.annotations.filter { $0.shouldDisplay && $0.type != "Link" && $0.type != "Popup" }
                guard !visible.isEmpty else { return }
                var box = CGRect(origin: .zero, size: page.bounds(for: .cropBox).size)
                if page.rotation % 180 != 0 { box.size = CGSize(width: box.height, height: box.width) }
                context.beginPage(mediaBox: &box)
                UIGraphicsPushContext(context)
                for annotation in visible {
                    context.saveGState()
                    // PDFKit applies the crop offset and rotation of the page itself.
                    annotation.draw(with: .cropBox, in: context)
                    context.restoreGState()
                }
                UIGraphicsPopContext()
                context.endPage()
                numbers[index] = numbers.count + 1
            }
        }
        context.closePDF()
        return numbers.isEmpty ? (nil, [:]) : (data as Data, numbers)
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
