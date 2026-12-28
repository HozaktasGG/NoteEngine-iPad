import NoteEngineCore
import SwiftUI

/// Chooses where a cut-out question goes.
struct ClipSheet: View {
    let session: NotebookSession
    let region: PageRegion
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var preview: UIImage?
    @State private var target: AppModel.ClipTarget?
    @State private var title = ""
    @State private var addsBlankPage = false
    @State private var isWorking = false

    private var newNotebook: AppModel.ClipTarget { .newNotebook(title: title.trimmingCharacters(in: .whitespaces)) }
    private var isNew: Bool { if case .newNotebook = target { true } else { false } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Group {
                        if let preview {
                            Image(uiImage: preview).resizable().scaledToFit()
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 180)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Color.white))
                    .accessibilityLabel("Preview of the cut-out")
                }
                Section("Put on a new page in") {
                    row("New notebook", systemImage: "square.and.pencil", isSelected: isNew) { target = newNotebook }
                        .accessibilityIdentifier("clip-new-notebook")
                    if isNew {
                        TextField("Title", text: $title).accessibilityIdentifier("clip-title")
                    }
                    ForEach(notebooks) { notebook in
                        row(
                            notebook.id == session.id ? "\(notebook.title) (after this page)" : notebook.title,
                            systemImage: notebook.kind == .pdf ? "doc.richtext" : "note.text", isSelected: target == .notebook(notebook.id)
                        ) { target = .notebook(notebook.id) }
                    }
                }
                Section {
                    Toggle("Add an empty page for the solution", isOn: $addsBlankPage)
                } footer: {
                    Text("The rest of the page below the question is free in any case.")
                }
            }
            .navigationTitle("Cut Out")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await add() } }
                        .disabled(isWorking || target == nil || (isNew && title.trimmingCharacters(in: .whitespaces).isEmpty))
                        .accessibilityIdentifier("clip-add")
                }
            }
        }
        .onAppear {
            title = "\(session.manifest.title) – Exercises"
            let last = model.lastClipTarget.flatMap { id in notebooks.first { $0.id == id } }
            target = last.map { .notebook($0.id) } ?? newNotebook
        }
        .task { preview = await makePreview() }
    }

    /// The last target first, then open tabs, then what was changed last.
    private var notebooks: [NotebookManifest] {
        let open = Set(model.tabs.map(\.id))
        func rank(_ notebook: NotebookManifest) -> Int {
            notebook.id == model.lastClipTarget ? 0 : notebook.id == session.id ? 1 : open.contains(notebook.id) ? 2 : 3
        }
        return model.library.notebooks.filter { !$0.isDeleted && !$0.isArchived }
            .sorted { rank($0) == rank($1) ? $0.modifiedAt > $1.modifiedAt : rank($0) < rank($1) }
    }

    private func row(_ title: String, systemImage: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage).foregroundStyle(Theme.text)
                Spacer()
                if isSelected { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(accent) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func add() async {
        guard let target else { return }
        isWorking = true
        defer { isWorking = false }
        let final = isNew ? newNotebook : target // The title may have changed since the row was tapped.
        guard await model.insertClip(region, of: session, into: final, addsBlankPage: addsBlankPage) else { return }
        session.isSelectingRegion = false
        dismiss()
    }

    private func makePreview() async -> UIImage? {
        guard let page = session.document.pages.first(where: { $0.id == region.pageID }) else { return nil }
        let clip = try? await PDFClipper.makeClip(of: page, area: region.rect, named: "Preview") { id in
            session.document.assets.first { $0.id == id }.flatMap(session.assetURL)
        }
        guard let clip, let source = PDFSource(url: clip.url) else { return nil }
        defer { try? FileManager.default.removeItem(at: clip.url) }
        let size = CGSize(width: clip.size.width, height: clip.size.height)
        return UIGraphicsImageRenderer(size: size).image { renderer in
            source.draw(pageIndex: 0, rotation: 0, size: clip.size, in: renderer.cgContext)
        }
    }
}
