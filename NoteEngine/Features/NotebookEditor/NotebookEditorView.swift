import NoteEngineCore
import SwiftUI

/// The editor: tabs and toolbar on top, one or two notebooks below. The toolbar always belongs to the
/// notebook that was touched last.
struct EditorView: View {
    @Environment(AppModel.self) private var model
    @State private var isShowingPages = false
    @AppStorage("splitRatio") private var ratio = 0.5
    @State private var startRatio: Double?

    var body: some View {
        @Bindable var model = model
        if let focused = model.activeSession {
            VStack(spacing: 0) {
                if !model.isFullScreen {
                    EditorTabBar()
                    EditorToolbar(session: focused, tools: $model.settings.tools, isShowingPages: $isShowingPages)
                        .id(ObjectIdentifier(focused))
                }
                HStack(spacing: 0) {
                    if model.settings.toolbar.edge == .left { rail(focused) }
                    panes
                    if model.settings.toolbar.edge == .right { rail(focused) }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .overlay(alignment: .topTrailing) { if model.isFullScreen { fullScreenControls(focused) } }
            .sheet(isPresented: $isShowingPages) { PageOverview(session: focused) }
        }
    }

    /// Writing tools beside the page. They stay in full screen, where the top toolbar disappears.
    private func rail(_ session: NotebookSession) -> some View {
        @Bindable var model = model
        return ScrollView(.vertical, showsIndicators: false) {
            WritingTools(session: session, tools: $model.settings.tools, axis: .vertical).padding(.vertical, 8)
        }
        .frame(width: 52)
        .background(Theme.elevated.ignoresSafeArea(edges: .bottom))
    }

    private var panes: some View {
        GeometryReader { proxy in
            let sessions = model.visibleSessions
            // Side by side only while each half is wide enough to write on.
            let isStacked = proxy.size.width < proxy.size.height
            let length = isStacked ? proxy.size.height : proxy.size.width
            let first = sessions.count == 2 ? (length * ratio).rounded() : length
            let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                    if index == 1 { divider(isStacked: isStacked, length: length) }
                    let size = index == 0 ? first : length - first - 1
                    EditorPane(session: session)
                        .frame(width: isStacked ? proxy.size.width : max(size, 0), height: isStacked ? max(size, 0) : proxy.size.height)
                }
            }
        }
    }

    private func divider(isStacked: Bool, length: CGFloat) -> some View {
        Rectangle()
            .fill(Theme.border)
            .frame(width: isStacked ? nil : 1, height: isStacked ? 1 : nil)
            .overlay {
                Capsule()
                    .fill(Theme.secondaryText)
                    .frame(width: isStacked ? 44 : 5, height: isStacked ? 5 : 44)
                    .padding(12)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { value in
                                let start = startRatio ?? ratio
                                startRatio = start
                                let moved = isStacked ? value.translation.height : value.translation.width
                                ratio = min(max(start + Double(moved / max(length, 1)), 0.25), 0.75)
                            }
                            .onEnded { _ in startRatio = nil })
                    .onTapGesture(count: 2) { ratio = 0.5 }
                    .accessibilityLabel("Resize split")
            }
            .zIndex(1)
    }

    private func fullScreenControls(_ session: NotebookSession) -> some View {
        HStack(spacing: 2) {
            IconButton(title: "Undo", systemImage: "arrow.uturn.backward") { session.undo() }.disabled(!session.canUndo)
            IconButton(title: "Redo", systemImage: "arrow.uturn.forward") { session.redo() }.disabled(!session.canRedo)
            IconButton(title: "Exit full screen", systemImage: "arrow.down.right.and.arrow.up.left") { model.isFullScreen = false }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .padding(12)
        .padding(.trailing, model.settings.toolbar.edge == .right ? 52 : 0)
    }
}

/// One notebook: canvas and page strip.
private struct EditorPane: View {
    let session: NotebookSession
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent

    var body: some View {
        @Bindable var model = model
        @Bindable var session = session
        VStack(spacing: 0) {
            if model.isSplit && !model.isFullScreen { header }
            NotebookCanvasView(
                session: session, tools: $model.settings.tools, allowsFingerDrawing: model.settings.allowsFingerDrawing,
                filter: model.settings.selectionFilter, onTouch: { model.focus(session.id) },
                onCopy: { model.copy($0) }, onOpenSource: { clip in Task { await model.openSource(of: clip) } })
                .id(ObjectIdentifier(session)) // Restoring a version replaces the session of the same notebook.
                .ignoresSafeArea(edges: model.isFullScreen && !model.isSplit ? .all : [])
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        SaveFailureBanner(state: session.saveState)
                        if session.isSelectingRegion { RegionHint(session: session) } else { ProtectedLayerNotice(session: session) }
                    }
                }
                .clipped()
            if model.settings.showsPageStrip && !model.isFullScreen {
                PageStrip(session: session).simultaneousGesture(TapGesture().onEnded { model.focus(session.id) })
            }
        }
        .sheet(item: $session.selectedRegion) { ClipSheet(session: session, region: $0) }
        .alert(
            "Damaged page", isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } }),
            presenting: session.notice
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }

    /// Says which notebook is which, and which one the toolbar acts on.
    private var header: some View {
        let isFocused = session.id == model.activeTabID
        return HStack(spacing: 6) {
            Text(session.manifest.title)
                .font(.footnote.weight(isFocused ? .semibold : .regular))
                .foregroundStyle(isFocused ? Theme.text : Theme.secondaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.closeSplit(keeping: model.panes.first { $0 != session.id }) } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.secondaryText)
                    .frame(width: 40, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(session.manifest.title) side")
        }
        .padding(.leading, 14)
        .frame(height: 32)
        .background(Theme.secondaryBackground)
        .overlay(alignment: .top) { Rectangle().fill(isFocused ? accent : Color.clear).frame(height: 2) }
        .contentShape(Rectangle())
        .onTapGesture { model.focus(session.id) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pane-\(session.manifest.title)")
    }
}

private struct RegionHint: View {
    let session: NotebookSession

    var body: some View {
        HStack(spacing: 12) {
            Label("Draw a frame around a question or figure", systemImage: "crop").foregroundStyle(Theme.text)
            Button("Cancel") { session.isSelectingRegion = false }.fontWeight(.semibold)
        }
        .font(.footnote)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(Theme.elevated).shadow(color: Color.black.opacity(0.25), radius: 8, y: 2))
        .padding(.top, 10)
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
            splitMenu
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }

    private var splitMenu: some View {
        Menu {
            if model.isSplit {
                Button("Close split view", systemImage: "rectangle") { model.closeSplit() }
                Button("Swap sides", systemImage: "arrow.left.arrow.right") { model.swapPanes() }
            } else {
                Section("Open side by side") {
                    ForEach(candidates) { notebook in
                        Button(notebook.title, systemImage: notebook.kind == .pdf ? "doc.richtext" : "note.text") {
                            Task { await model.open(notebook.id, beside: true) }
                        }
                    }
                }
            }
        } label: { MenuIcon(systemImage: "rectangle.split.2x1") }
            .accessibilityLabel("Split view")
            .disabled(!model.isSplit && candidates.isEmpty)
    }

    /// Open tabs first, then what was changed last.
    private var candidates: [NotebookManifest] {
        let open = model.tabs.map(\.manifest)
        let recent = model.library.notebooks
            .filter { notebook in !notebook.isDeleted && !notebook.isArchived && !open.contains { $0.id == notebook.id } }
            .sorted { $0.modifiedAt > $1.modifiedAt }
        return Array((open + recent).filter { !model.panes.contains($0.id) }.prefix(12))
    }

    private func tab(_ session: NotebookSession) -> some View {
        let isActive = model.panes.contains(session.id)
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
            .accessibilityAddTraits(session.id == model.activeTabID ? .isSelected : [])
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
            if !model.panes.contains(session.id) {
                Button("Open side by side", systemImage: "rectangle.split.2x1") { model.activate(session.id, beside: true) }
            }
            Button("Rename…", systemImage: "pencil") { dialogs.renaming = session.manifest }
            Button("Close", systemImage: "xmark") { Task { await model.close(session.id) } }
        }
    }
}
