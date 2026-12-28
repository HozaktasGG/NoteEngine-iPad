import NoteEngineCore
import Observation
import SwiftUI

/// Rename, move, delete and folder dialogs, shared by sidebar, browser, home and editor.
@MainActor
@Observable
final class LibraryDialogs {
    var renaming: NotebookManifest?
    var moving: NotebookSelection?
    var deletingForever: NotebookSelection?
    var editingFolder: Folder?
    var deletingFolder: Folder?
}

struct NotebookSelection: Identifiable, Equatable {
    let ids: Set<UUID>
    var id: Int { ids.hashValue }
}

extension View {
    func libraryDialogs(_ dialogs: LibraryDialogs) -> some View { modifier(LibraryDialogsModifier(dialogs: dialogs)) }
}

private struct LibraryDialogsModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Bindable var dialogs: LibraryDialogs
    @State private var title = ""

    func body(content: Content) -> some View {
        content
            .alert("Rename notebook", isPresented: isPresent($dialogs.renaming), presenting: dialogs.renaming) { notebook in
                TextField("Title", text: $title)
                Button("Rename") { Task { await model.library.rename(notebook.id, to: title) } }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: dialogs.renaming) { _, notebook in title = notebook?.title ?? title }
            .alert(
                "Delete permanently?", isPresented: isPresent($dialogs.deletingForever), presenting: dialogs.deletingForever
            ) { selection in
                Button("Delete", role: .destructive) { Task { await model.library.deletePermanently(selection.ids) } }
                Button("Cancel", role: .cancel) {}
            } message: { selection in
                Text("\(selection.ids.count) notebook(s) will be removed from this iPad. This cannot be undone.")
            }
            .alert("Delete folder?", isPresented: isPresent($dialogs.deletingFolder), presenting: dialogs.deletingFolder) { folder in
                Button("Delete", role: .destructive) { Task { await model.deleteFolder(folder.id) } }
                Button("Cancel", role: .cancel) {}
            } message: { folder in
                Text("“\(folder.name)” and its subfolders will be deleted. The notebooks inside move to Recently Deleted.")
            }
            .sheet(item: $dialogs.moving) { MoveNotebooksSheet(selection: $0) }
            .sheet(item: $dialogs.editingFolder) { FolderEditorSheet(folder: $0) }
    }

    private func isPresent<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

/// Context menu for one or several notebooks.
struct NotebookMenu: View {
    let notebooks: [NotebookManifest]
    @Environment(AppModel.self) private var model
    @Environment(LibraryDialogs.self) private var dialogs

    private var ids: Set<UUID> { Set(notebooks.map(\.id)) }

    var body: some View {
        if notebooks.contains(where: \.isDeleted) {
            Button("Restore", systemImage: "arrow.uturn.backward") { Task { await model.library.restore(ids) } }
            Button("Delete permanently…", systemImage: "trash", role: .destructive) {
                dialogs.deletingForever = NotebookSelection(ids: ids)
            }
        } else {
            if let notebook = notebooks.first, notebooks.count == 1 {
                Button("Open", systemImage: "book") { Task { await model.open(notebook.id) } }
                if model.activeTabID != nil && !model.panes.contains(notebook.id) {
                    Button("Open side by side", systemImage: "rectangle.split.2x1") { Task { await model.open(notebook.id, beside: true) } }
                }
                Button("Rename…", systemImage: "pencil") { dialogs.renaming = notebook }
                Button(
                    notebook.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: notebook.isFavorite ? "star.slash" : "star"
                ) { Task { await model.library.toggleFavorite(notebook.id) } }
                Menu("Export", systemImage: "square.and.arrow.up") { ExportButtons(notebook: notebook, pageID: nil) }
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { Task { await model.library.duplicate(ids) } }
            Button("Move to…", systemImage: "folder") { dialogs.moving = NotebookSelection(ids: ids) }
            let isArchived = notebooks.allSatisfy(\.isArchived)
            Button(isArchived ? "Unarchive" : "Archive", systemImage: isArchived ? "tray.and.arrow.up" : "archivebox") {
                Task { await model.library.setArchived(!isArchived, ids) }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.moveToTrash(ids) } }
        }
    }
}

struct ExportButtons: View {
    let notebook: NotebookManifest
    /// Offers this page as an image when set.
    let pageID: UUID?
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Annotated PDF", systemImage: "doc.richtext") { Task { await model.export(notebook.id, as: .annotatedPDF) } }
        if notebook.kind == .pdf {
            Button("Original PDF", systemImage: "doc") { Task { await model.export(notebook.id, as: .originalPDF) } }
        }
        if let pageID {
            Button("Current page as PNG", systemImage: "photo") { Task { await model.export(notebook.id, as: .pageImage(pageID)) } }
        }
        Button("NoteEngine file (editable)", systemImage: "shippingbox") { Task { await model.export(notebook.id, as: .notebook) } }
    }
}
