import NoteEngineCore
import SwiftUI

/// The window: sidebar, notebook browser and main area. On narrow windows (portrait, Split View) the
/// two side panels become drawers so that the canvas keeps its space.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var dialogs = LibraryDialogs()
    @AppStorage("sidebarWidth") private var sidebarWidth = 250.0
    @AppStorage("browserWidth") private var browserWidth = 268.0

    /// Between a 13" iPad in portrait (1032) and the smallest full-screen landscape width (1080).
    private static let compactWidth: CGFloat = 1050

    var body: some View {
        @Bindable var model = model
        GeometryReader { proxy in
            let isCompact = proxy.size.width < Self.compactWidth
            ZStack(alignment: .leading) {
                Theme.background.ignoresSafeArea()
                if isCompact { compactLayout } else { regularLayout }
            }
            .onChange(of: isCompact, initial: true) { _, isCompact in
                model.isSidebarVisible = !isCompact
                model.isBrowserVisible = !isCompact
            }
        }
        .overlay(alignment: .bottom) { ToastView() }
        .overlay { ActivityOverlay(activity: model.activity) }
        .persistentSystemOverlays(model.isFullScreen ? .hidden : .automatic)
        .statusBarHidden(model.isFullScreen)
        .libraryDialogs(dialogs)
        .sheet(isPresented: $model.isCreatingNotebook) { NewNotebookSheet() }
        .sheet(item: $model.sharedFile) { ShareSheet(url: $0.url) }
        .fileImporter(
            isPresented: $model.isImporting, allowedContentTypes: [.pdf, .noteEngineNotebook],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): Task { await model.importFiles(urls) }
            case .failure(let error): model.show(error, title: "The files could not be opened")
            }
        }
        .alert(
            model.alert?.title ?? "", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
            presenting: model.alert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        // Last, so that the sheets above inherit them too.
        .environment(dialogs)
        .environment(\.accent, Color(model.settings.accent))
        .tint(Color(model.settings.accent))
        .preferredColorScheme(colorScheme)
    }

    private var colorScheme: ColorScheme? {
        switch model.settings.theme {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }

    private var showsEditor: Bool { model.destination == .library && model.activeSession != nil }

    private var regularLayout: some View {
        HStack(spacing: 0) {
            if model.isSidebarVisible && !model.isFullScreen {
                SidebarView().frame(width: sidebarWidth)
                PanelResizer(width: $sidebarWidth, range: 200...320)
            }
            if showsEditor && model.isBrowserVisible && !model.isFullScreen {
                NotebookBrowserView(style: .column).frame(width: browserWidth)
                PanelResizer(width: $browserWidth, range: 230...420)
            }
            mainArea.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.snappy(duration: 0.25), value: model.isSidebarVisible)
        .animation(.snappy(duration: 0.25), value: model.isBrowserVisible)
        .animation(.snappy(duration: 0.25), value: model.isFullScreen)
    }

    private var compactLayout: some View {
        ZStack(alignment: .leading) {
            mainArea.frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsEditor && model.isBrowserVisible && !model.isFullScreen {
                Drawer(close: { model.isBrowserVisible = false }) {
                    NotebookBrowserView(style: .column).frame(width: 300)
                }
            }
            if model.isSidebarVisible && !model.isFullScreen {
                Drawer(close: { model.isSidebarVisible = false }) { SidebarView().frame(width: 260) }
            }
        }
        .animation(.snappy(duration: 0.25), value: model.isSidebarVisible)
        .animation(.snappy(duration: 0.25), value: model.isBrowserVisible)
        // Choosing something in a drawer reveals the result.
        .onChange(of: model.destination) { model.isSidebarVisible = false }
        .onChange(of: model.library.query.scope) { model.isSidebarVisible = false }
        .onChange(of: model.activeTabID) {
            model.isSidebarVisible = false
            model.isBrowserVisible = false
        }
    }

    @ViewBuilder private var mainArea: some View {
        switch model.destination {
        case .home:
            HomeView()
        case .settings:
            SettingsView()
        case .library:
            if model.activeSession != nil {
                EditorView()
            } else {
                NotebookBrowserView(style: .full)
            }
        }
    }
}

private struct Drawer<Content: View>: View {
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture(perform: close)
                .accessibilityLabel("Close panel")
                .accessibilityAddTraits(.isButton)
            content
                .shadow(color: Color.black.opacity(0.3), radius: 18)
                .transition(.move(edge: .leading))
        }
    }
}

private struct ToastView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent

    var body: some View {
        ZStack {
            if let toast = model.toast {
                HStack(spacing: 16) {
                    Label(toast.text, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.text).lineLimit(1)
                    Button("Open") { open(toast, beside: false) }.accessibilityIdentifier("toast-open")
                    if model.activeSession != nil && model.activeTabID != toast.notebookID && !model.isSplit {
                        Button("Open beside") { open(toast, beside: true) }.accessibilityIdentifier("toast-open-beside")
                    }
                }
                .fontWeight(.semibold)
                .font(.subheadline)
                .foregroundStyle(accent)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Capsule().fill(Theme.elevated).shadow(color: Color.black.opacity(0.35), radius: 14, y: 4))
                .padding(.bottom, 112)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: toast.id) {
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled, model.toast == toast { model.toast = nil }
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: model.toast)
    }

    private func open(_ toast: Toast, beside: Bool) {
        model.toast = nil
        Task { await model.open(toast.notebookID, page: toast.page, beside: beside) }
    }
}

private struct ActivityOverlay: View {
    let activity: BlockingActivity?

    var body: some View {
        if let activity {
            ZStack {
                Color.black.opacity(0.4).ignoresSafeArea()
                VStack(spacing: 14) {
                    if let progress = activity.progress {
                        ProgressView(value: min(max(progress, 0), 1)).frame(width: 220)
                    } else {
                        ProgressView()
                    }
                    Text(activity.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
                }
                .padding(24)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous).fill(Theme.elevated))
            }
            .accessibilityElement(children: .combine)
        }
    }
}
