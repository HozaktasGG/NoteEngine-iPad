import NoteEngineCore
import SwiftUI

struct FolderEditorSheet: View {
    @State var folder: Folder
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNameFocused: Bool

    private static let icons = [
        "folder.fill", "function", "bolt.fill", "drop.fill", "flame.fill", "gearshape.2.fill", "hammer.fill",
        "atom", "cube.fill", "chart.xyaxis.line", "book.closed.fill", "graduationcap.fill", "cpu", "wind",
    ]

    private var isNew: Bool { model.library.folders[folder.id] == nil }
    private var name: String { folder.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Fluid Mechanics", text: $folder.name)
                        .focused($isNameFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityIdentifier("folder-name")
                }
                Section("Color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
                        ForEach(Folder.palette, id: \.self) { color in
                            ColorDot(color: color, isSelected: folder.color == color, size: 30) { folder.color = color }
                        }
                    }
                }
                Section("Icon") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
                        ForEach(Self.icons, id: \.self) { icon in
                            IconButton(
                                title: icon, systemImage: icon, isSelected: folder.icon == icon, tint: Color(folder.color)
                            ) { folder.icon = icon }
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Folder" : "Edit Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.isEmpty) }
            }
            .onAppear { isNameFocused = isNew }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard !name.isEmpty else { return }
        folder.name = name
        let folder = folder
        Task { await model.library.saveFolder(folder) }
        dismiss()
    }
}

struct MoveNotebooksSheet: View {
    let selection: NotebookSelection
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button { move(to: nil) } label: { Label("No folder", systemImage: "tray") }
                ForEach(model.library.folders.rows(respectingCollapse: false)) { row in
                    Button { move(to: row.id) } label: {
                        Label { Text(row.folder.name) } icon: {
                            Image(systemName: row.folder.icon).foregroundStyle(Color(row.folder.color))
                        }
                        .padding(.leading, CGFloat(row.depth) * 20)
                    }
                }
            }
            .foregroundStyle(Theme.text)
            .navigationTitle("Move \(selection.ids.count) Notebook(s)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func move(to folder: UUID?) {
        Task { await model.library.move(selection.ids, to: folder) }
        dismiss()
    }
}

struct NewNotebookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var folderID: UUID?
    @State private var paper = Paper()
    @State private var pageSize = PageSize.a4
    @State private var template: CustomTemplate?
    @FocusState private var isTitleFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                        .focused($isTitleFocused)
                        .submitLabel(.done)
                        .onSubmit(create)
                        .accessibilityIdentifier("notebook-title")
                    Picker("Folder", selection: $folderID) {
                        Text("None").tag(UUID?.none)
                        ForEach(model.library.folders.rows(respectingCollapse: false)) { row in
                            Text(String(repeating: "    ", count: row.depth) + row.folder.name).tag(UUID?.some(row.id))
                        }
                    }
                }
                if template == nil {
                    Section("Page") { PageSizePicker(size: $pageSize, offersBoard: true) }
                    Section("Paper") { PaperPicker(paper: $paper) }
                }
                Section {
                    TemplatePicker(selected: template) { template = $0 }
                } header: {
                    Text("Your templates")
                } footer: {
                    Text("Use a PDF or picture as paper, for example a lab form.")
                }
            }
            .navigationTitle("New Notebook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create).accessibilityIdentifier("create-notebook")
                }
            }
        }
        .onAppear {
            folderID = model.library.currentFolder
            paper = model.settings.defaultPaper
            pageSize = model.settings.defaultPageSize
            isTitleFocused = true
        }
    }

    private func create() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Untitled \(Date().formatted(date: .abbreviated, time: .omitted))" : trimmed
        Task {
            if let notebook = await model.library.create(title: name, folderID: folderID, paper: paper, pageSize: pageSize, template: template) {
                await model.open(notebook.id)
            }
        }
        dismiss()
    }
}
