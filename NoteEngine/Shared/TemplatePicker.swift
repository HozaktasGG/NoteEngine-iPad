import NoteEngineCore
import SwiftUI
import UniformTypeIdentifiers

/// The user's own paper: PDFs and pictures.
struct TemplatePicker: View {
    let selected: CustomTemplate?
    let select: (CustomTemplate?) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @State private var isImporting = false
    @State private var renaming: CustomTemplate?
    @State private var name = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                Button { isImporting = true } label: {
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .overlay { Image(systemName: "plus").foregroundStyle(Theme.secondaryText) }
                            .frame(width: 66, height: 88)
                        Text("Add…").font(.caption2).foregroundStyle(Theme.text)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add paper template from PDF or picture")
                ForEach(model.templates) { template in
                    let isSelected = template.id == selected?.id
                    Button { select(isSelected ? nil : template) } label: {
                        VStack(spacing: 6) {
                            TemplateThumbnail(template: template)
                                .frame(width: 66, height: 88)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(isSelected ? accent : Theme.border, lineWidth: isSelected ? 2 : 1))
                            Text(template.name).font(.caption2).foregroundStyle(Theme.text).lineLimit(1).frame(width: 70)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Template \(template.name)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .contextMenu {
                        Button("Rename…", systemImage: "pencil") {
                            name = template.name
                            renaming = template
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            if isSelected { select(nil) }
                            Task { await model.deleteTemplate(template) }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf, .image]) { result in
            guard case .success(let url) = result else { return }
            Task { if let template = await model.addTemplate(from: url) { select(template) } }
        }
        .alert("Rename template", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { template in
            TextField("Name", text: $name)
            Button("Rename") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { Task { await model.renameTemplate(template, to: trimmed) } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct TemplateThumbnail: View {
    let template: CustomTemplate
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?

    var body: some View {
        ZStack { if let image { Image(uiImage: image).resizable().scaledToFit() } }
            .task(id: template.id) {
                let page = Page(size: template.size, background: .pdf(assetID: template.id, pageIndex: 0, rotation: 0))
                let url = model.store.templateURL(template.id)
                image = await model.thumbnails.page(
                    key: "template-\(template.id)", content: PageBackgroundContent(page: page) { _ in url }, layers: page.layers,
                    drawings: [:], width: 66)
            }
    }
}
