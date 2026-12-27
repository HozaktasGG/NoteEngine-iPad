import NoteEngineCore
import SwiftUI
import UniformTypeIdentifiers

/// The notebook list: a narrow column next to the editor, or the whole main area.
struct NotebookBrowserView: View {
    enum Style { case column, full }

    let style: Style
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @AppStorage("browserUsesGrid") private var usesGrid = true
    @State private var selection: Set<UUID> = []
    @State private var isSelecting = false
    @State private var isDropTargeted = false

    private var library: LibraryModel { model.library }
    private var showsGrid: Bool { style == .full && usesGrid }

    var body: some View {
        let results = library.results
        VStack(alignment: .leading, spacing: 12) {
            header(results)
            searchField
            if library.query.scope != .recentlyDeleted { filters }
            if results.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    if showsGrid { grid(results) } else { list(results) }
                }
                .scrollDismissesKeyboard(.immediately)
            }
            if isSelecting { selectionBar(results) }
        }
        .padding(.horizontal, style == .full ? 24 : 12)
        .padding(.top, 14)
        .background((style == .full ? Theme.background : Theme.secondaryBackground).ignoresSafeArea())
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Theme.Radius.large).strokeBorder(accent, lineWidth: 3).padding(6).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.pdf, .noteEngineNotebook], isTargeted: $isDropTargeted, perform: importDropped)
        .onChange(of: library.query.scope) { endSelection() }
    }

    // MARK: Header

    private var title: String {
        switch library.query.scope {
        case .all: "My Notes"
        case .folder(let id): library.folders[id]?.name ?? "Folder"
        case .pdfs: "PDF Library"
        case .favorites: "Favorites"
        case .archived: "Archive"
        case .recentlyDeleted: "Recently Deleted"
        }
    }

    private func header(_ results: [NotebookManifest]) -> some View {
        HStack(spacing: 4) {
            if !model.isSidebarVisible {
                IconButton(title: "Show sidebar", systemImage: "sidebar.left") { model.isSidebarVisible = true }
            }
            Text(title)
                .font(style == .full ? .title.weight(.bold) : .title3.weight(.bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if library.query.scope == .recentlyDeleted {
                if !results.isEmpty { deleteAllButton(results) }
            } else {
                viewMenu
                addMenu
            }
        }
    }

    private var viewMenu: some View {
        @Bindable var library = library
        return Menu {
            Picker("Sort by", selection: $library.query.sort) {
                ForEach(LibrarySort.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            Picker("Order", selection: $library.query.ascending) {
                Text("Descending").tag(false)
                Text("Ascending").tag(true)
            }
            if style == .full {
                Picker("Layout", selection: $usesGrid) {
                    Label("Grid", systemImage: "square.grid.2x2").tag(true)
                    Label("List", systemImage: "list.bullet").tag(false)
                }
            }
            Divider()
            Button("Select", systemImage: "checkmark.circle") { isSelecting = true }
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.text).frame(width: 36, height: 36)
        }
        .accessibilityLabel("Sort and view options")
    }

    private var addMenu: some View {
        Menu {
            Button("New notebook", systemImage: "square.and.pencil") { model.isCreatingNotebook = true }
            Button("Import PDF or notebook", systemImage: "square.and.arrow.down") { model.isImporting = true }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(accent))
        } primaryAction: {
            model.isCreatingNotebook = true
        }
        .accessibilityLabel("New notebook")
        .accessibilityIdentifier("new-notebook")
    }

    private func deleteAllButton(_ results: [NotebookManifest]) -> some View {
        DeleteAllButton(ids: Set(results.map(\.id)))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
            TextField("Search notes…", text: Binding(get: { library.query.searchText }, set: { library.search($0) }))
                .autocorrectionDisabled()
                .foregroundStyle(Theme.text)
                .accessibilityIdentifier("library-search")
            if !library.query.searchText.isEmpty {
                Button { library.search("") } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryText) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(Theme.elevated))
        .frame(maxWidth: 520)
    }

    private var filters: some View {
        HStack(spacing: 4) {
            ForEach(LibraryFilter.allCases, id: \.self) { filter in
                let isSelected = library.query.filter == filter
                Button { library.query.filter = filter } label: {
                    Text(filter.displayName)
                        .font(.footnote.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Theme.text : Theme.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(isSelected ? Theme.hover : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if !library.isLoaded {
            ProgressView()
        } else if !library.query.searchText.isEmpty {
            EmptyState(systemImage: "magnifyingglass", title: "No results", message: "Titles, folders and text inside PDFs are searched. Handwriting search is planned for phase 5.")
        } else if library.query.scope == .recentlyDeleted {
            EmptyState(systemImage: "trash", title: "Nothing here", message: "Deleted notebooks stay here for 30 days.")
        } else {
            EmptyState(systemImage: "note.text", title: "No notebooks", message: "Create a notebook with +, or drop a PDF here to annotate it.")
        }
    }

    // MARK: Results

    private func grid(_ results: [NotebookManifest]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 22, alignment: .top)], alignment: .leading, spacing: 24) {
            ForEach(results) { notebook in
                item(notebook) { NotebookCard(notebook: notebook, match: match(notebook), isSelected: selection.contains(notebook.id)) }
            }
        }
        .padding(.vertical, 8)
    }

    private func list(_ results: [NotebookManifest]) -> some View {
        LazyVStack(spacing: 4) {
            ForEach(results) { notebook in
                item(notebook) {
                    NotebookRow(
                        notebook: notebook, match: match(notebook),
                        isSelected: isSelecting ? selection.contains(notebook.id) : notebook.id == model.activeTabID)
                }
            }
        }
        .padding(.bottom, 16)
    }

    private func match(_ notebook: NotebookManifest) -> Int? { library.contentMatches[notebook.id] }

    private func item(_ notebook: NotebookManifest, @ViewBuilder label: () -> some View) -> some View {
        Button { tap(notebook) } label: { label() }
            .buttonStyle(.plain)
            .contextMenu {
                let targets = selection.contains(notebook.id) ? library.results.filter { selection.contains($0.id) } : [notebook]
                NotebookMenu(notebooks: targets)
            }
            .draggable(DragItem.notebook(notebook.id).string)
            .accessibilityLabel("\(notebook.title), \(notebook.pageCount) pages, \(notebook.modifiedAt.shortDescription)")
            .accessibilityIdentifier("notebook-\(notebook.title)")
    }

    private func tap(_ notebook: NotebookManifest) {
        if isSelecting {
            if selection.remove(notebook.id) == nil { selection.insert(notebook.id) }
        } else if notebook.isDeleted {
            model.alert = AppAlert(title: "This notebook is in Recently Deleted", message: "Touch and hold it, then choose Restore to open it again.")
        } else {
            let page = match(notebook)
            Task { await model.open(notebook.id, page: page) }
        }
    }

    // MARK: Multi-selection

    private func selectionBar(_ results: [NotebookManifest]) -> some View {
        HStack(spacing: 12) {
            Button("Done", action: endSelection)
            Spacer()
            Text("\(selection.count) selected").font(.footnote).foregroundStyle(Theme.secondaryText)
            Spacer()
            Menu {
                NotebookMenu(notebooks: results.filter { selection.contains($0.id) })
            } label: {
                Label("Actions", systemImage: "ellipsis.circle")
            }
            .disabled(selection.isEmpty)
        }
        .padding(.vertical, 12)
    }

    private func endSelection() {
        isSelecting = false
        selection = []
    }

    // MARK: Drag and drop from other apps

    private func importDropped(_ providers: [NSItemProvider]) -> Bool {
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await provider.copyFile(ofTypes: [.pdf, .noteEngineNotebook]) { urls.append(url) }
            }
            await model.importFiles(urls)
        }
        return !providers.isEmpty
    }
}

private struct DeleteAllButton: View {
    let ids: Set<UUID>
    @Environment(LibraryDialogs.self) private var dialogs

    var body: some View {
        Button("Delete all…", role: .destructive) { dialogs.deletingForever = NotebookSelection(ids: ids) }
            .font(.subheadline)
            .foregroundStyle(Theme.error)
    }
}

extension NSItemProvider {
    /// Copies a dropped file, which the system deletes as soon as its callback returns.
    func copyFile(ofTypes types: [UTType]) async -> URL? {
        guard let type = types.first(where: { hasItemConformingToTypeIdentifier($0.identifier) }) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url, let copy = try? TemporaryFiles.url(
                    named: url.deletingPathExtension().lastPathComponent, extension: url.pathExtension.lowercased()) else {
                    return continuation.resume(returning: nil)
                }
                do {
                    try FileManager.default.copyItem(at: url, to: copy)
                    continuation.resume(returning: copy)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
