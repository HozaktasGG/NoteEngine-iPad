import NoteEngineCore
import SwiftUI

struct NotebookEditorView: View {
    let session: NotebookSession
    @Environment(AppModel.self) private var model
    @State private var isShowingPages = false

    var body: some View {
        @Bindable var model = model
        @Bindable var session = session
        VStack(spacing: 0) {
            if !model.isFullScreen {
                EditorTabBar()
                EditorToolbar(session: session, tools: $model.settings.tools, isShowingPages: $isShowingPages)
            }
            NotebookCanvasView(
                session: session, tools: $model.settings.tools, allowsFingerDrawing: model.settings.allowsFingerDrawing)
                .id(ObjectIdentifier(session)) // Restoring a version replaces the session of the same notebook.
                .ignoresSafeArea(edges: model.isFullScreen ? .all : [])
                .overlay(alignment: .topTrailing) { if model.isFullScreen { fullScreenControls } }
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        SaveFailureBanner(state: session.saveState)
                        ProtectedLayerNotice(session: session)
                    }
                }
            if model.settings.showsPageStrip && !model.isFullScreen { PageStrip(session: session) }
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $isShowingPages) { PageOverview(session: session) }
        .alert(
            "Damaged page", isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } }),
            presenting: session.notice
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }

    private var fullScreenControls: some View {
        HStack(spacing: 2) {
            IconButton(title: "Undo", systemImage: "arrow.uturn.backward") { session.undo() }.disabled(!session.canUndo)
            IconButton(title: "Redo", systemImage: "arrow.uturn.forward") { session.redo() }.disabled(!session.canRedo)
            IconButton(title: "Exit full screen", systemImage: "arrow.down.right.and.arrow.up.left") { model.isFullScreen = false }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .padding(12)
    }
}

/// Saving normally needs no attention. A failure does, at once.
private struct SaveFailureBanner: View {
    let state: SaveState

    var body: some View {
        if case .failed(let reason) = state {
            Label("Not saved: \(reason) Trying again…", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Capsule().fill(Color(HexColor(rgb: 0xB3303F))))
                .padding(.top, 10)
        }
    }
}

struct EditorTabBar: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryDialogs.self) private var dialogs

    var body: some View {
        HStack(spacing: 6) {
            if !model.isSidebarVisible {
                IconButton(title: "Show sidebar", systemImage: "sidebar.left") { model.isSidebarVisible = true }
            }
            IconButton(title: model.isBrowserVisible ? "Hide notebook list" : "Show notebook list", systemImage: "list.bullet.rectangle") {
                model.isBrowserVisible.toggle()
            }
            .keyboardShortcut("\\", modifiers: .command)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.tabs) { session in tab(session) }
                }
            }
            Menu {
                Button("New notebook", systemImage: "square.and.pencil") { model.isCreatingNotebook = true }
                    .keyboardShortcut("n", modifiers: .command)
                Button("Import PDF or notebook", systemImage: "square.and.arrow.down") { model.isImporting = true }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Reopen closed tab", systemImage: "arrow.counterclockwise") { Task { await model.reopenClosedTab() } }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(!model.canReopenTab)
            } label: { MenuIcon(systemImage: "plus") }
            .accessibilityLabel("New tab")
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }

    private func tab(_ session: NotebookSession) -> some View {
        let isActive = session.id == model.activeTabID
        return HStack(spacing: 6) {
            Button { model.activate(session.id) } label: {
                Text(session.manifest.title)
                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Theme.text : Theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: 190)
                    .padding(.leading, 14)
                    .frame(height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tab-\(session.manifest.title)")
            .accessibilityAddTraits(isActive ? .isSelected : [])
            Button { Task { await model.close(session.id) } } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(session.manifest.title)")
        }
        .background(
            UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.medium, topTrailingRadius: Theme.Radius.medium, style: .continuous)
                .fill(isActive ? Theme.elevated : Color.clear))
        .contextMenu {
            Button("Rename…", systemImage: "pencil") { dialogs.renaming = session.manifest }
            Button("Close", systemImage: "xmark") { Task { await model.close(session.id) } }
        }
    }
}
