import NoteEngineCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(spacing: 8) {
                    if !model.isSidebarVisible {
                        IconButton(title: "Show sidebar", systemImage: "sidebar.left") { model.isSidebarVisible = true }
                    }
                    Text("Home").font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { model.isImporting = true } label: { Label("Import PDF", systemImage: "square.and.arrow.down") }
                        .buttonStyle(SecondaryButtonStyle())
                        .keyboardShortcut("o", modifiers: .command)
                    Button { model.isCreatingNotebook = true } label: { Label("New notebook", systemImage: "plus") }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut("n", modifiers: .command)
                }
                if model.library.isLoaded { content } else { ProgressView().frame(maxWidth: .infinity) }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
    }

    @ViewBuilder private var content: some View {
        let recents = Array(model.library.recents.prefix(8))
        if recents.isEmpty {
            EmptyState(
                systemImage: "pencil.and.scribble", title: "Your workspace is empty",
                message: "Create a notebook to start writing, or import a lecture PDF to annotate it. Everything stays on this iPad.")
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        } else {
            section("Continue") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(recents) { notebook in
                            Button { Task { await model.open(notebook.id) } } label: {
                                NotebookCard(notebook: notebook, match: nil, isSelected: false).frame(width: 156)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { NotebookMenu(notebooks: [notebook]) }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        let courses = model.library.folders.children(of: nil)
        if !courses.isEmpty {
            section("Courses") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    ForEach(courses) { folder in
                        Button { model.showLibrary(.folder(folder.id)) } label: { courseTile(folder) }.buttonStyle(.plain)
                    }
                }
            }
        }
        backupReminder
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func courseTile(_ folder: Folder) -> some View {
        HStack(spacing: 14) {
            Image(systemName: folder.icon).font(.title3).foregroundStyle(Color(folder.color)).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(model.library.count(in: folder.id)) notebooks").font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous).fill(Theme.elevated))
        .hoverEffect(.lift)
    }

    /// Notes live only on this iPad, so a missing backup deserves a visible reminder.
    @ViewBuilder private var backupReminder: some View {
        let last = model.settings.lastBackupAt
        let isDue = last.map { Date().timeIntervalSince($0) > 14 * 86_400 } ?? (model.library.active.count >= 3)
        if isDue {
            HStack(spacing: 14) {
                Image(systemName: "externaldrive.badge.exclamationmark").font(.title3).foregroundStyle(Theme.warning)
                Text(last.map { "Your last backup was on \($0.formatted(date: .abbreviated, time: .omitted))." }
                    ?? "You have no backup yet. Notes are stored only on this iPad.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Button("Back up…") { model.destination = .settings }.buttonStyle(SecondaryButtonStyle())
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous).fill(Theme.elevated))
        }
    }
}
