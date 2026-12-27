import Foundation
import NoteEngineCore
import PDFKit

struct PDFOutlineItem: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    /// 0 for the top level.
    let level: Int
    let pageIndex: Int
}

struct PDFSearchHit: Identifiable, Hashable, Sendable {
    let id: Int
    let pageIndex: Int
    /// The match and the text around it.
    let before: String
    let match: String
    let after: String
    /// One area per line of the match, in the PDF's own coordinates.
    let areas: [CGRect]
}

/// Table of contents and text search of one PDF. Opens the file a second time, so that a long search
/// never makes page rendering wait.
actor PDFNavigator {
    private let document: PDFDocument?
    static let maximumHits = 300

    init(url: URL) { document = PDFDocument(url: url) }

    func outline() -> [PDFOutlineItem] {
        var items: [PDFOutlineItem] = []
        func visit(_ outline: PDFOutline, level: Int) {
            // Files with thousands of entries or a damaged, endlessly nested outline exist.
            guard level < 12 else { return }
            for index in 0..<outline.numberOfChildren where items.count < 5000 {
                guard let child = outline.child(at: index) else { continue }
                if let page = child.destination?.page, let number = document?.index(for: page), number != NSNotFound {
                    items.append(PDFOutlineItem(
                        id: items.count, title: child.label ?? "Page \(number + 1)", level: level, pageIndex: number))
                }
                visit(child, level: level + 1)
            }
        }
        if let root = document?.outlineRoot { visit(root, level: 0) }
        return items
    }

    /// Finds text regardless of case and accents. Stops early when the surrounding task is cancelled.
    func search(_ query: String) async -> [PDFSearchHit] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let document, query.count > 1 else { return [] }
        var hits: [PDFSearchHit] = []
        for index in 0..<document.pageCount {
            await Task.yield()
            if Task.isCancelled { return [] }
            autoreleasepool {
                guard let page = document.page(at: index), let string = page.string else { return }
                let text = string as NSString
                var start = 0
                while hits.count < Self.maximumHits {
                    let range = text.range(
                        of: query, options: [.caseInsensitive, .diacriticInsensitive],
                        range: NSRange(location: start, length: text.length - start))
                    guard range.location != NSNotFound, range.length > 0 else { break }
                    start = NSMaxRange(range)
                    hits.append(Self.hit(range, in: text, on: page, index: index, id: hits.count))
                }
            }
            if hits.count >= Self.maximumHits { break }
        }
        return hits
    }

    private static func hit(_ range: NSRange, in text: NSString, on page: PDFPage, index: Int, id: Int) -> PDFSearchHit {
        func context(_ location: Int, _ end: Int) -> String {
            let range = text.rangeOfComposedCharacterSequences(for: NSRange(location: location, length: end - location))
            return text.substring(with: range).components(separatedBy: .whitespacesAndNewlines).joined(separator: " ")
        }
        let end = NSMaxRange(range)
        let selection = page.selection(for: range)
        return PDFSearchHit(
            id: id, pageIndex: index,
            before: context(max(range.location - 30, 0), range.location), match: context(range.location, end),
            after: context(end, min(end + 60, text.length)),
            areas: selection?.selectionsByLine().map { $0.bounds(for: page) } ?? [])
    }
}
