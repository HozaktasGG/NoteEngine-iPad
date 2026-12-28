import NoteEngineCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var usage: StorageUsage?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Group {
                    Section("Appearance") {
                        Picker("Theme", selection: $model.settings.theme) {
                            ForEach(AppTheme.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        HStack(spacing: 10) {
                            Text("Accent color")
                            Spacer()
                            ForEach(AppSettings.accents, id: \.self) { color in
                                ColorDot(color: color, isSelected: model.settings.accent == color, size: 24) { model.settings.accent = color }
                            }
                        }
                    }
                    Section {
                        Toggle("Draw with finger", isOn: $model.settings.allowsFingerDrawing)
                    } header: {
                        Text("Apple Pencil")
                    } footer: {
                        Text("Off: fingers scroll and only Apple Pencil draws. On: one finger draws and two fingers scroll. Double tap and squeeze follow the choice in Settings › Apple Pencil.")
                    }
                    toolbarSection
                    Section("New notebooks") {
                        PageSizePicker(size: $model.settings.defaultPageSize)
                        PaperPicker(paper: $model.settings.defaultPaper)
                    }
                    BackupSection()
                    storage
                    Section("About") {
                        LabeledContent("Version", value: "\(AppInfo.version) (\(AppInfo.build))")
                        LabeledContent("Privacy", value: "No account, no network access")
                    }
                }
                .listRowBackground(Theme.elevated)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .toolbar {
                if !model.isSidebarVisible {
                    ToolbarItem(placement: .topBarLeading) {
                        IconButton(title: "Show sidebar", systemImage: "sidebar.left") { model.isSidebarVisible = true }
                    }
                }
            }
        }
        .task(id: model.library.notebooks) { usage = try? await model.store.storageUsage() }
    }

    private var toolbarSection: some View {
        @Bindable var model = model
        return Section {
            Picker("Position", selection: $model.settings.toolbar.edge) {
                ForEach(ToolbarEdge.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("toolbar-position")
            ForEach(model.settings.toolbar.order, id: \.self) { tool in
                let isVisible = !model.settings.toolbar.hidden.contains(tool)
                Toggle(isOn: Binding(get: { isVisible }, set: { show in
                    model.settings.toolbar.setHidden(!show, tool)
                    // The active tool must stay reachable.
                    let visible = model.settings.toolbar.visible
                    if !visible.contains(where: { $0.tool == model.settings.tools.selected }) { model.settings.tools.select(visible[0].tool) }
                })) {
                    Label(tool.displayName, systemImage: tool.systemImage)
                }
                .disabled(isVisible && model.settings.toolbar.visible.count == 1)
            }
            .onMove { source, destination in
                guard let from = source.first else { return }
                model.settings.toolbar.move(model.settings.toolbar.order[from], to: destination > from ? destination - 1 : destination)
            }
        } header: {
            Text("Writing tools")
        } footer: {
            Text("Hold and drag a tool to change its place. If you write with your left hand, tools on the right stay clear of your arm.")
        }
    }

    private var storage: some View {
        Section("Storage on this iPad") {
            if let usage {
                row("Handwriting", usage.handwriting)
                row("Imported PDFs", usage.importedFiles)
                row("Page structure", usage.metadata)
                row("Older versions", usage.versions)
                row("Recently Deleted", usage.recentlyDeleted)
                row("Total", usage.total).fontWeight(.semibold)
            } else {
                ProgressView()
            }
        }
    }

    private func row(_ title: String, _ bytes: Int64) -> some View {
        LabeledContent(title, value: bytes.formatted(.byteCount(style: .file)))
    }
}

private struct BackupSection: View {
    @Environment(AppModel.self) private var model
    @State private var backupFile: URL?
    @State private var isChoosingBackup = false
    @State private var candidate: Candidate?

    private struct Candidate { let url: URL; let info: BackupInfo }

    var body: some View {
        Section {
            LabeledContent("Last backup", value: model.settings.lastBackupAt?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
            Button("Back up everything…", systemImage: "externaldrive.badge.plus") {
                Task { backupFile = await model.createBackup() }
            }
            .accessibilityIdentifier("create-backup")
            .fileMover(isPresented: Binding(get: { backupFile != nil }, set: { if !$0 { backupFile = nil } }), file: backupFile) { result in
                switch result {
                case .success: model.settings.lastBackupAt = .documentNow
                case .failure(let error): model.show(error, title: "The backup could not be saved")
                }
            }
            Button("Restore from backup…", systemImage: "arrow.counterclockwise") { isChoosingBackup = true }
                .fileImporter(isPresented: $isChoosingBackup, allowedContentTypes: [.noteEngineBackup]) { result in
                    guard case .success(let url) = result else { return }
                    Task {
                        if let info = await model.inspectBackup(url) { candidate = Candidate(url: url, info: info) }
                    }
                }
                .confirmationDialog(
                    "Restore backup", isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }),
                    titleVisibility: .visible, presenting: candidate
                ) { candidate in
                    Button("Add to current library") { Task { await model.restoreBackup(candidate.url, mode: .merge) } }
                    Button("Replace current library", role: .destructive) {
                        Task { await model.restoreBackup(candidate.url, mode: .replace) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { candidate in
                    Text("Created \(candidate.info.createdAt.formatted(date: .long, time: .shortened)) with \(candidate.info.notebookCount) notebooks. Adding keeps everything you have now. Replacing moves current notebooks to Recently Deleted.")
                }
        } header: {
            Text("Backup")
        } footer: {
            Text("A backup is one file with all notebooks, PDFs, folders and settings. Save it outside this iPad, for example to a USB drive or a cloud folder in Files. Deleting the app deletes its notes; a backup brings them back.")
        }
    }
}
