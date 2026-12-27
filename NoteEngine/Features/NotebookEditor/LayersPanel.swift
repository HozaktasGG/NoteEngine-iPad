import NoteEngineCore
import SwiftUI

/// Layers of the current page, front to back. Pens and erasers only ever change the active layer.
struct LayersPanel: View {
    let session: NotebookSession
    @Environment(\.accent) private var accent
    @State private var renaming: Layer?
    @State private var name = ""
    /// Opacity while the slider moves; written, as one undo step, when it is released.
    @State private var draftOpacity: Double?

    private var page: Page { session.currentPage }
    private var frontToBack: [Layer] { page.layers.reversed() }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Layers").font(.headline)
                    Text("Page \(session.currentPageIndex + 1)").font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                IconButton(title: "Add layer", systemImage: "plus") { session.addLayer() }
                    .accessibilityIdentifier("add-layer")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            List {
                ForEach(frontToBack) { row($0) }
                    .onMove(perform: move)
                    .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 48)
            .scrollContentBackground(.hidden)
            .frame(height: min(CGFloat(page.layers.count) * 50 + 8, 330))
            Label(page.background.pdfAssetID == nil ? "Paper" : "PDF page", systemImage: "lock.doc")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            Divider()
            opacity.padding(16)
        }
        .frame(width: 330)
        .alert("Rename layer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { layer in
            TextField("Name", text: $name)
            Button("Rename") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { session.updateLayer(layer.id) { $0.name = trimmed } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func row(_ layer: Layer) -> some View {
        let isActive = layer.id == page.activeLayerID
        return HStack(spacing: 0) {
            IconButton(title: "\(layer.isVisible ? "Hide" : "Show") \(layer.name)", systemImage: layer.isVisible ? "eye" : "eye.slash") {
                session.updateLayer(layer.id) { $0.isVisible.toggle() }
            }
            Button { session.activateLayer(layer.id) } label: {
                Text(layer.name)
                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(layer.isVisible ? Theme.text : Theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("layer-\(layer.name)")
            .accessibilityAddTraits(isActive ? .isSelected : [])
            IconButton(
                title: "\(layer.isLocked ? "Unlock" : "Lock") \(layer.name)", systemImage: layer.isLocked ? "lock.fill" : "lock.open",
                tint: layer.isLocked ? Theme.warning : Theme.secondaryText
            ) {
                session.updateLayer(layer.id) { $0.isLocked.toggle() }
            }
            Menu { menu(layer) } label: { MenuIcon(systemImage: "ellipsis") }
                .accessibilityLabel("Options for \(layer.name)")
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(isActive ? accent.opacity(0.2) : Color.clear))
    }

    @ViewBuilder private func menu(_ layer: Layer) -> some View {
        Button("Rename…", systemImage: "pencil") {
            name = layer.name
            renaming = layer
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { Task { await session.duplicateLayer(layer.id) } }
        Button("Merge with layer below", systemImage: "arrow.triangle.merge") { Task { await session.mergeLayerDown(layer.id) } }
            .disabled(page.mergeTarget(for: layer.id) == nil)
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { session.deleteLayer(layer.id) }
            .disabled(page.layers.count == 1)
    }

    private var opacity: some View {
        let layer = page.activeLayer
        return HStack(spacing: 12) {
            Text("Opacity").font(.footnote.weight(.medium))
            Slider(
                value: Binding(get: { draftOpacity ?? layer.opacity }, set: { draftOpacity = $0 }), in: 0.1...1, step: 0.05
            ) { isEditing in
                guard !isEditing, let value = draftOpacity else { return }
                session.updateLayer(layer.id) { $0.opacity = value }
                draftOpacity = nil
            }
            .accessibilityLabel("Opacity of \(layer.name)")
            Text("\(Int(((draftOpacity ?? layer.opacity) * 100).rounded())) %")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard let first = source.first else { return }
        var layers = frontToBack
        let id = layers[first].id
        layers.move(fromOffsets: source, toOffset: destination)
        guard let position = layers.firstIndex(where: { $0.id == id }) else { return }
        session.moveLayer(id, to: layers.count - 1 - position)
    }
}

/// Explains why the pen does nothing, with the way out.
struct ProtectedLayerNotice: View {
    let session: NotebookSession

    var body: some View {
        let layer = session.currentPage.activeLayer
        if layer.isLocked || !layer.isVisible {
            HStack(spacing: 10) {
                Label("“\(layer.name)” is \(layer.isVisible ? "locked" : "hidden")", systemImage: layer.isVisible ? "lock.fill" : "eye.slash")
                    .foregroundStyle(Theme.text)
                Button(layer.isVisible ? "Unlock" : "Show") {
                    session.updateLayer(layer.id) { if $0.isVisible { $0.isLocked = false } else { $0.isVisible = true } }
                }
                .fontWeight(.semibold)
                .accessibilityIdentifier("unprotect-layer")
            }
            .font(.footnote)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Capsule().fill(Theme.elevated).shadow(color: Color.black.opacity(0.25), radius: 8, y: 2))
            .padding(.top, 10)
        }
    }
}
