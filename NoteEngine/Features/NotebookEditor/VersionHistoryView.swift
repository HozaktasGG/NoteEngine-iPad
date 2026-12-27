import NoteEngineCore
import PencilKit
import SwiftUI

/// Earlier states of a notebook with a preview of every page.
struct VersionHistoryView: View {
    let session: NotebookSession
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [NotebookVersion]?
    @State private var selectedID: UUID?
    @State private var document: NotebookDocument?
    @State private var failure: String?
    @State private var isNaming = false
    @State private var name = ""

    private var selected: NotebookVersion? { versions?.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                list.frame(width: 250)
                Rectangle().fill(Theme.border).frame(width: 1)
                preview.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Version History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Save version…") {
                        name = ""
                        isNaming = true
                    }
                }
            }
        }
        .task { await reload() }
        .task(id: selectedID) { await loadPreview() }
        .alert("Save version", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") { Task { await saveVersion() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Versions you save yourself are kept until you delete them.")
        }
    }

    @ViewBuilder private var list: some View {
        if let versions, versions.isEmpty {
            EmptyState(
                systemImage: "clock.arrow.circlepath", title: "No versions yet",
                message: "NoteEngine saves one when you start changing a notebook, and then every ten minutes.")
        } else {
            List(versions ?? []) { version in
                let isSelected = version.id == selectedID
                Button { selectedID = version.id } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(version.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(Theme.text)
                        Text(detail(version)).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(isSelected ? Theme.hover : Color.clear)
                .accessibilityIdentifier("version-\(version.reason.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) { Task { await delete(version) } }
                }
                .contextMenu {
                    Button("Delete", systemImage: "trash", role: .destructive) { Task { await delete(version) } }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func detail(_ version: NotebookVersion) -> String {
        let pages = "\(version.pageCount) page\(version.pageCount == 1 ? "" : "s")"
        return switch version.reason {
        case .automatic: pages
        case .manual: "\(version.name ?? "Saved") · \(pages)"
        case .beforeRestore: "Before restoring · \(pages)"
        }
    }

    @ViewBuilder private var preview: some View {
        if let failure {
            EmptyState(systemImage: "exclamationmark.triangle", title: "This version is damaged", message: failure)
        } else if let selected, let document {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 16)], spacing: 16) {
                        ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                            VStack(spacing: 5) {
                                VersionPageThumbnail(session: session, version: selected, document: document, page: page)
                                Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .padding(18)
                }
                VStack(spacing: 8) {
                    Button("Restore this version") {
                        Task { if await model.restore(selected, in: session) { dismiss() } }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("restore-version")
                    Text("The current state is saved as a version first, so you can go back.")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(Theme.secondaryBackground)
            }
        } else if selectedID != nil {
            ProgressView()
        }
    }

    private func reload() async {
        // Without this, what was written in the last second would be missing.
        await session.flush()
        do {
            let loaded = try await model.store.versions(of: session.id)
            versions = loaded
            if !loaded.contains(where: { $0.id == selectedID }) { selectedID = loaded.first?.id }
        } catch {
            versions = []
            model.show(error, title: "The history could not be read")
        }
    }

    private func loadPreview() async {
        document = nil
        failure = nil
        guard let selected else { return }
        do { document = try await model.store.document(of: selected, notebook: session.id) } catch { failure = error.localizedDescription }
    }

    private func saveVersion() async {
        await session.flush()
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        do {
            let version = try await model.store.createVersion(of: session.id, reason: .manual, name: trimmed.isEmpty ? nil : trimmed)
            selectedID = version?.id
            await reload()
        } catch {
            model.show(error, title: "The version could not be saved")
        }
    }

    private func delete(_ version: NotebookVersion) async {
        do {
            try await model.store.deleteVersion(version.id, of: session.id)
        } catch {
            model.show(error, title: "The version could not be deleted")
        }
        await reload()
    }
}

private struct VersionPageThumbnail: View {
    let session: NotebookSession
    let version: NotebookVersion
    let document: NotebookDocument
    let page: Page
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?

    private static let width: CGFloat = 120

    var body: some View {
        ZStack {
            Color.white
            if let image { Image(uiImage: image).resizable().scaledToFit() }
        }
        .frame(width: Self.width, height: min(max(Self.width * page.size.height / page.size.width, 60), 190))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .task(id: "\(version.id)-\(page.id)") {
            image = nil
            var drawings: [UUID: PKDrawing] = [:]
            for layer in page.layers where layer.isVisible {
                if let data = try? await model.store.readInk(of: version, notebook: session.id, layer: layer.id) {
                    drawings[layer.id] = try? PKDrawing(data: data)
                }
            }
            let content = PageBackgroundContent(page: page) { id in
                document.assets.first { $0.id == id }.flatMap(session.assetURL)
            }
            let rendered = await model.thumbnails.page(
                key: "version-\(version.id)-\(page.id)", content: content, layers: page.layers, drawings: drawings, width: Self.width)
            if !Task.isCancelled { image = rendered }
        }
    }
}
