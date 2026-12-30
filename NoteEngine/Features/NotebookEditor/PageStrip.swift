import NoteEngineCore
import SwiftUI

struct PageThumbnail: View {
    let session: NotebookSession
    let page: Page
    let width: CGFloat
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?

    var body: some View {
        // A whiteboard shows its used area, whatever shape that has.
        let height = page.size.isBoard ? width : min(max(width * page.size.height / page.size.width, width * 0.5), width * 1.6)
        ZStack {
            Color.white
            if let image { Image(uiImage: image).resizable().scaledToFit() }
        }
        .frame(width: width, height: height)
        .task(id: session.thumbnailKey(for: page)) {
            // Wait for a pause in writing before refreshing a thumbnail that is already shown.
            if image != nil { try? await Task.sleep(for: .milliseconds(700)) }
            guard !Task.isCancelled else { return }
            let key = session.thumbnailKey(for: page)
            let drawings = await session.visibleInk(of: page)
            let rendered = await model.thumbnails.page(
                key: key, content: session.backgroundContent(of: page), layers: page.layers, drawings: drawings, width: width)
            if !Task.isCancelled, let rendered { image = rendered }
        }
    }
}

/// Thumbnails, page number and zoom below the canvas.
struct PageStrip: View {
    let session: NotebookSession
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 14) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in
                            thumbnail(page, index)
                        }
                        Button { session.addPage(after: session.currentPageIndex) } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .frame(width: 52, height: 60)
                                .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Theme.elevated))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add page")
                        .accessibilityIdentifier("add-page")
                    }
                    .padding(.horizontal, 14)
                }
                .onChange(of: session.currentPageIndex, initial: true) { _, index in
                    guard session.document.pages.indices.contains(index) else { return }
                    withAnimation(.snappy) { proxy.scrollTo(session.document.pages[index].id, anchor: .center) }
                }
            }
            Text("\(session.currentPageIndex + 1) / \(session.document.pages.count)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .accessibilityLabel("Page \(session.currentPageIndex + 1) of \(session.document.pages.count)")
                .accessibilityIdentifier("page-number")
            zoomControls
        }
        .padding(.trailing, 14)
        .frame(height: 96)
        .background(Theme.secondaryBackground.ignoresSafeArea(edges: .bottom))
    }

    private func thumbnail(_ page: Page, _ index: Int) -> some View {
        let isCurrent = index == session.currentPageIndex
        return Button { session.canvas?.scroll(toPage: index, animated: true) } label: {
            VStack(spacing: 3) {
                PageThumbnail(session: session, page: page, width: 46)
                    .frame(maxHeight: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .padding(3)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(isCurrent ? accent : Color.clear, lineWidth: 2.5))
                    .overlay(alignment: .topTrailing) {
                        if page.bookmark != nil {
                            Image(systemName: "bookmark.fill").font(.system(size: 12)).foregroundStyle(accent).padding(.trailing, 7)
                        }
                    }
                Text("\(index + 1)")
                    .font(.caption2.weight(isCurrent ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(isCurrent ? accent : Theme.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .contextMenu { PageMenu(session: session, page: page, index: index) }
        .accessibilityLabel("Page \(index + 1)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// In a split workspace the shortcuts belong to the active half.
    private func shortcut(_ key: KeyEquivalent) -> KeyboardShortcut? {
        session.id == model.activeTabID ? KeyboardShortcut(key, modifiers: .command) : nil
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            IconButton(title: "Zoom out", systemImage: "minus") { session.canvas?.zoom(by: 1 / 1.25) }
                .keyboardShortcut(shortcut("-"))
            Menu {
                Button("Fit width") { session.canvas?.zoomToFitWidth() }.keyboardShortcut(shortcut("0"))
                Button("Fit page") { session.canvas?.zoomToFitPage() }.keyboardShortcut(shortcut("9"))
                Button("100 %") { session.canvas?.zoom(by: 1 / session.scale) }
            } label: {
                Text("\(Int((session.scale * 100).rounded())) %")
                    .font(.footnote.weight(.medium).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .frame(width: 56, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Zoom, \(Int((session.scale * 100).rounded())) percent")
            IconButton(title: "Zoom in", systemImage: "plus") { session.canvas?.zoom(by: 1.25) }
                .keyboardShortcut(shortcut("="))
        }
        .background(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(Theme.elevated))
    }
}

private struct PageMenu: View {
    let session: NotebookSession
    let page: Page
    let index: Int

    var body: some View {
        Button(page.bookmark == nil ? "Add bookmark" : "Remove bookmark", systemImage: page.bookmark == nil ? "bookmark" : "bookmark.slash") {
            session.setBookmark(page.bookmark == nil ? "Page \(index + 1)" : nil, onPage: page.id)
        }
        Button("Insert page after", systemImage: "plus") { session.addPage(after: index) }
        Button("Duplicate", systemImage: "plus.square.on.square") { Task { await session.duplicatePage(page.id) } }
        Button("Rotate", systemImage: "rotate.right") { Task { await session.rotatePage(page.id) } }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { session.deletePages([page.id]) }
    }
}

/// All pages in a grid: jump, reorder by drag and drop, delete several at once.
struct PageOverview: View {
    let session: NotebookSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var dropTarget: UUID?
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 20)], spacing: 22) {
                    ForEach(Array(session.document.pages.enumerated()), id: \.element.id) { index, page in cell(page, index) }
                }
                .padding(24)
            }
            .background(Theme.background)
            .navigationTitle(isSelecting ? "\(selection.count) selected" : "\(session.document.pages.count) pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isSelecting {
                        Button("Delete", role: .destructive) {
                            session.deletePages(selection)
                            endSelection()
                        }
                        .disabled(selection.isEmpty)
                    } else {
                        Button("Select") { isSelecting = true }.accessibilityIdentifier("select-pages")
                    }
                }
                if isSelecting {
                    ToolbarItemGroup(placement: .bottomBar) {
                        copyMenu
                        Spacer()
                        Button("Export as PDF", systemImage: "square.and.arrow.up") {
                            let pages = selection
                            // The share sheet cannot open on top of this one.
                            dismiss()
                            Task {
                                try? await Task.sleep(for: .milliseconds(600))
                                await model.export(session.id, as: .selectedPages(pages))
                            }
                        }
                        .labelStyle(.titleAndIcon)
                        .disabled(selection.isEmpty)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { if isSelecting { endSelection() } else { dismiss() } }
                }
            }
        }
    }

    private var copyMenu: some View {
        Menu("Copy to…", systemImage: "doc.on.doc") {
            Button("New notebook", systemImage: "square.and.pencil") {
                copy(to: .newNotebook(title: "\(session.manifest.title) – Pages"))
            }
            Section("Add to the end of") {
                ForEach(targets) { notebook in Button(notebook.title) { copy(to: .notebook(notebook.id)) } }
            }
        }
        .labelStyle(.titleAndIcon)
        .disabled(selection.isEmpty)
    }

    private var targets: [NotebookManifest] {
        let open = Set(model.tabs.map(\.id))
        return Array(model.library.notebooks.filter { !$0.isDeleted && !$0.isArchived && $0.id != session.id }
            .sorted { open.contains($0.id) != open.contains($1.id) ? open.contains($0.id) : $0.modifiedAt > $1.modifiedAt }.prefix(12))
    }

    private func copy(to target: AppModel.ClipTarget) {
        let pages = selection
        dismiss()
        Task { await model.copyPages(pages, of: session, into: target) }
    }

    private func endSelection() {
        isSelecting = false
        selection = []
    }

    private func cell(_ page: Page, _ index: Int) -> some View {
        let isMarked = isSelecting ? selection.contains(page.id) : index == session.currentPageIndex
        return Button {
            if isSelecting {
                if selection.remove(page.id) == nil { selection.insert(page.id) }
            } else {
                session.canvas?.scroll(toPage: index, animated: false)
                dismiss()
            }
        } label: {
            VStack(spacing: 6) {
                PageThumbnail(session: session, page: page, width: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(isMarked || dropTarget == page.id ? accent : Theme.border, lineWidth: isMarked || dropTarget == page.id ? 3 : 1))
                Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .contextMenu { PageMenu(session: session, page: page, index: index) }
        .draggable(DragItem.page(page.id).string)
        .dropDestination(for: String.self) { items, _ in
            guard case .page(let id)? = items.compactMap(DragItem.init).first,
                  session.document.pageIndex(of: id) != nil else { return false }
            session.movePage(id, to: index)
            return true
        } isTargeted: { isTargeted in
            if isTargeted { dropTarget = page.id } else if dropTarget == page.id { dropTarget = nil }
        }
        .accessibilityLabel("Page \(index + 1)")
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }
}
