import NoteEngineCore
import SwiftUI

/// Finds a place in the notebook: bookmarks, the PDF's table of contents, and text in the PDF.
struct ContentsPanel: View {
    let session: NotebookSession
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.bookmarks
    @State private var outline: [Located<PDFOutlineItem>]?
    @State private var query = ""
    @State private var hits: [Located<PDFSearchHit>] = []
    @State private var isSearching = false
    @State private var navigators: [(asset: UUID, navigator: PDFNavigator)] = []
    @State private var renaming: Page?
    @State private var title = ""

    /// An entry of one of the notebook's PDFs.
    private struct Located<Item: Identifiable>: Identifiable where Item.ID == Int {
        let asset: UUID
        let item: Item
        var id: String { "\(asset)-\(item.id)" }
    }

    private enum Tab: String, CaseIterable { case bookmarks = "Bookmarks", outline = "Contents", search = "Search" }

    /// Notebooks without a PDF have only bookmarks.
    private var hasPDF: Bool { session.document.sourcePDF != nil }

    var body: some View {
        VStack(spacing: 0) {
            if !hasPDF {
                Text("Bookmarks").font(.headline).padding(.vertical, 14)
            } else {
                Picker("Section", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(14)
            }
            switch tab {
            case .bookmarks: bookmarks
            case .outline: contents
            case .search: search
            }
        }
        .frame(width: 360, height: 500, alignment: .top)
        .task {
            var items: [Located<PDFOutlineItem>] = []
            for asset in session.document.sourcePDFs {
                guard let url = session.assetURL(asset) else { continue }
                let navigator = PDFNavigator(url: url)
                navigators.append((asset.id, navigator))
                items += await navigator.outline().map { Located(asset: asset.id, item: $0) }
            }
            outline = items
            if !items.isEmpty, !session.document.pages.contains(where: { $0.bookmark != nil }) { tab = .outline }
        }
        .alert("Bookmark", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { page in
            TextField("Title", text: $title)
            Button("Save") {
                let trimmed = title.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { session.setBookmark(trimmed, onPage: page.id) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Bookmarks

    private var bookmarks: some View {
        let marked = session.document.pages.enumerated().filter { $0.element.bookmark != nil }
        let current = session.currentPage
        return VStack(spacing: 0) {
            Button {
                session.setBookmark(current.bookmark == nil ? "Page \(session.currentPageIndex + 1)" : nil, onPage: current.id)
            } label: {
                Label(
                    current.bookmark == nil ? "Bookmark page \(session.currentPageIndex + 1)" : "Remove bookmark from page \(session.currentPageIndex + 1)",
                    systemImage: current.bookmark == nil ? "bookmark" : "bookmark.slash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("toggle-bookmark")
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            if marked.isEmpty {
                EmptyState(systemImage: "bookmark", title: "No bookmarks", message: "Bookmark pages you come back to often.")
            } else {
                list(marked, id: \.element.id) { entry in
                    row(entry.element.bookmark ?? "", page: entry.offset) { go(to: entry.offset) }
                        .contextMenu {
                            Button("Rename…", systemImage: "pencil") {
                                title = entry.element.bookmark ?? ""
                                renaming = entry.element
                            }
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                session.setBookmark(nil, onPage: entry.element.id)
                            }
                        }
                }
            }
        }
    }

    // MARK: Table of contents

    @ViewBuilder private var contents: some View {
        if let outline {
            if outline.isEmpty {
                EmptyState(systemImage: "list.bullet.indent", title: "No table of contents", message: "This PDF does not include one. Bookmarks can take its place.")
            } else {
                list(outline, id: \.id) { entry in
                    let page = session.document.pageIndex(showing: entry.item.pageIndex, of: entry.asset)
                    row(entry.item.title, page: page, indent: entry.item.level) { if let page { go(to: page) } }.disabled(page == nil)
                }
            }
        } else {
            ProgressView().padding(40)
        }
    }

    // MARK: Search

    private var search: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
                TextField("Search in PDF", text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("pdf-search")
                if isSearching { ProgressView() }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(Theme.hover))
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            if !hits.isEmpty {
                Text(hits.count >= PDFNavigator.maximumHits ? "First \(hits.count) results" : "\(hits.count) result\(hits.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.bottom, 4)
                list(hits, id: \.id) { entry in
                    let hit = entry.item
                    let page = session.document.pageIndex(showing: hit.pageIndex, of: entry.asset)
                    Button { if let page { show(hit, on: page) } } label: {
                        HStack(alignment: .firstTextBaseline) {
                            (Text(hit.before).foregroundStyle(Theme.secondaryText) + Text(hit.match).bold()
                                + Text(hit.after).foregroundStyle(Theme.secondaryText))
                                .font(.footnote)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            pageNumber(page)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(page == nil)
                    .accessibilityIdentifier("search-hit-\(hit.id)")
                }
            } else if !isSearching {
                let isEmpty = query.trimmingCharacters(in: .whitespaces).count < 2
                EmptyState(
                    systemImage: "text.magnifyingglass", title: isEmpty ? "Search the PDF text" : "Nothing found",
                    message: isEmpty ? "Handwriting and scanned pages are not included." : "Handwriting and scanned pages are not searched.")
            }
        }
        .task(id: query) {
            guard !navigators.isEmpty, query.trimmingCharacters(in: .whitespaces).count > 1 else {
                hits = []
                isSearching = false
                return
            }
            try? await Task.sleep(for: .milliseconds(250)) // Wait for a pause in typing.
            guard !Task.isCancelled else { return }
            isSearching = true
            var found: [Located<PDFSearchHit>] = []
            for (asset, navigator) in navigators where found.count < PDFNavigator.maximumHits {
                found += await navigator.search(query).map { Located(asset: asset, item: $0) }
            }
            guard !Task.isCancelled else { return }
            hits = found
            isSearching = false
        }
    }

    private func show(_ hit: PDFSearchHit, on index: Int) {
        let areas = session.displayedAreas(hit.areas, onPage: index)
        if areas.isEmpty { session.canvas?.scroll(toPage: index, animated: false) } else { session.canvas?.reveal(areas, onPage: index) }
        dismiss()
    }

    // MARK: Rows

    private func go(to index: Int) {
        session.canvas?.scroll(toPage: index, animated: false)
        dismiss()
    }

    private func list<Items: RandomAccessCollection, ID: Hashable, Row: View>(
        _ items: Items, id: KeyPath<Items.Element, ID>, @ViewBuilder row: @escaping (Items.Element) -> Row
    ) -> some View {
        List {
            ForEach(items, id: id) { row($0) }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ title: String, page: Int?, indent: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(indent == 0 ? .medium : .regular))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .padding(.leading, CGFloat(min(indent, 6)) * 14)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                pageNumber(page)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func pageNumber(_ index: Int?) -> some View {
        Text(index.map { "\($0 + 1)" } ?? "–").font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondaryText)
    }
}
