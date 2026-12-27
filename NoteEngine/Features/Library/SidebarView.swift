import NoteEngineCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryDialogs.self) private var dialogs

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LogoMark()
                Text("NoteEngine").font(.title3.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                IconButton(title: "Hide sidebar", systemImage: "sidebar.left") { model.isSidebarVisible = false }
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.vertical, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    navigation
                    Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 12)
                    folders
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            footer
        }
        .background(Theme.sidebar.ignoresSafeArea())
    }

    @ViewBuilder private var navigation: some View {
        SidebarRow(title: "Home", systemImage: "house", isSelected: model.destination == .home) { model.destination = .home }
        scopeRow("My Notes", "note.text", .all)
        scopeRow("PDF Library", "doc.richtext", .pdfs)
        scopeRow("Favorites", "star", .favorites)
        ForEach(PlannedFeature.allCases, id: \.self) { PlannedRow(feature: $0) }
        scopeRow("Archive", "archivebox", .archived)
        scopeRow("Recently Deleted", "trash", .recentlyDeleted)
            .dropDestination(for: String.self) { items, _ in
                let ids = items.compactMap(DragItem.init).notebookIDs
                Task { await model.moveToTrash(ids) }
                return !ids.isEmpty
            }
    }

    private func scopeRow(_ title: String, _ systemImage: String, _ scope: LibraryScope) -> some View {
        SidebarRow(title: title, systemImage: systemImage, isSelected: isShowing(scope)) { model.showLibrary(scope) }
    }

    private func isShowing(_ scope: LibraryScope) -> Bool {
        model.destination == .library && model.library.query.scope == scope
    }

    @ViewBuilder private var folders: some View {
        HStack {
            Text("Courses").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
            Spacer()
            IconButton(title: "New folder", systemImage: "plus") { dialogs.editingFolder = Folder(name: "") }
        }
        .padding(.leading, 8)
        // Dropping on the heading moves a folder to the top level or a notebook out of its folder.
        .dropDestination(for: String.self) { items, _ in
            drop(items.compactMap(DragItem.init), into: nil)
        }

        if model.library.folders.folders.isEmpty {
            Text("Create a folder for each course to keep notebooks and PDFs together.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 8)
        }
        let pinned = model.library.folders.folders.filter(\.isPinned)
        if !pinned.isEmpty {
            ForEach(pinned) { folder in
                FolderRow(
                    row: FolderTree.Row(folder: folder, depth: 0, hasChildren: false), isShortcut: true,
                    isSelected: false, drop: { _, _ in false })
            }
            Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 6)
        }
        ForEach(model.library.folders.rows()) { row in
            FolderRow(row: row, isShortcut: false, isSelected: isShowing(.folder(row.id))) { items, edge in
                if let edge {
                    guard case .folder(let id)? = items.first else { return drop(items, into: row.id) }
                    Task { await model.library.moveFolder(id, edge, row.id) }
                    return true
                }
                return drop(items, into: row.id)
            }
        }
    }

    private func drop(_ items: [DragItem], into folder: UUID?) -> Bool {
        let notebooks = items.notebookIDs
        let folders = items.compactMap { if case .folder(let id) = $0 { id } else { nil } }
        Task {
            await model.library.move(notebooks, to: folder)
            for id in folders { await model.library.moveFolder(id, into: folder) }
        }
        return !notebooks.isEmpty || !folders.isEmpty
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.success).frame(width: 8, height: 8)
            Text("Offline ready").font(.footnote.weight(.medium)).foregroundStyle(Theme.secondaryText)
            Spacer()
            IconButton(title: "Settings", systemImage: "gearshape", isSelected: model.destination == .settings) {
                model.destination = .settings
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(Theme.elevated.opacity(0.6)))
        .padding(12)
    }
}

extension [DragItem] {
    var notebookIDs: Set<UUID> { Set(compactMap { if case .notebook(let id) = $0 { id } else { nil } }) }
}

private struct SidebarRow: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isSelected ? accent : Theme.text)
                    .frame(width: 24)
                Text(title).font(.subheadline.weight(isSelected ? .semibold : .regular)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 40)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(isSelected ? Theme.hover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Features of later roadmap phases. Listed so the plan is visible, never tappable.
enum PlannedFeature: CaseIterable {
    case flashcards, studyMode, formulaVault, engineeringTools, audio

    var title: String {
        switch self {
        case .flashcards: "Flashcards"
        case .studyMode: "Study Mode"
        case .formulaVault: "Formula Vault"
        case .engineeringTools: "Engineering Tools"
        case .audio: "Audio Recordings"
        }
    }

    var systemImage: String {
        switch self {
        case .flashcards: "rectangle.on.rectangle"
        case .studyMode: "play"
        case .formulaVault: "sum"
        case .engineeringTools: "square.grid.2x2"
        case .audio: "waveform"
        }
    }

    var phase: Int {
        switch self {
        case .formulaVault, .engineeringTools: 3
        case .flashcards, .studyMode, .audio: 4
        }
    }
}

private struct PlannedRow: View {
    let feature: PlannedFeature

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: feature.systemImage).font(.system(size: 16, weight: .medium)).frame(width: 24)
            Text(feature.title).font(.subheadline).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            Text("Phase \(feature.phase)").font(.caption2).fixedSize()
        }
        .foregroundStyle(Theme.secondaryText.opacity(0.7))
        .padding(.horizontal, 8)
        .frame(minHeight: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(feature.title), planned for phase \(feature.phase), not available yet")
    }
}

private struct FolderRow: View {
    let row: FolderTree.Row
    /// Pinned folders appear a second time at the top.
    let isShortcut: Bool
    let isSelected: Bool
    /// Items, and the edge for "place next to" or nil for "put inside".
    let drop: ([DragItem], FolderTree.Edge?) -> Bool

    @Environment(AppModel.self) private var model
    @Environment(LibraryDialogs.self) private var dialogs
    @Environment(\.accent) private var accent
    @State private var isTargeted = false

    private static let height: CGFloat = 40
    private var folder: Folder { row.folder }

    var body: some View {
        HStack(spacing: 6) {
            if row.hasChildren {
                Button {
                    Task { await model.library.updateFolder(folder.id) { $0.isCollapsed.toggle() } }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(folder.isCollapsed ? 0 : 90))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 18, height: Self.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(folder.isCollapsed ? "Expand \(folder.name)" : "Collapse \(folder.name)")
            } else {
                Color.clear.frame(width: 18)
            }
            Button { model.showLibrary(.folder(folder.id)) } label: {
                HStack(spacing: 10) {
                    Image(systemName: folder.icon).font(.system(size: 17)).foregroundStyle(Color(folder.color)).frame(width: 24)
                    Text(folder.name).font(.subheadline.weight(isSelected ? .semibold : .regular)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 4)
                    if isShortcut {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.secondaryText)
                    } else {
                        Text("\(model.library.count(in: folder.id))").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                    }
                }
                .frame(height: Self.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(row.depth) * 14)
        .padding(.trailing, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(isTargeted ? accent.opacity(0.25) : isSelected ? Theme.hover : Color.clear))
        .hoverEffect(.highlight)
        .draggable(DragItem.folder(folder.id).string)
        .dropDestination(for: String.self) { items, location in
            // The top and bottom quarter of a row mean "before" and "after", the middle "inside".
            let edge: FolderTree.Edge? =
                location.y < Self.height / 4 ? .before : location.y > Self.height * 3 / 4 ? .after : nil
            return drop(items.compactMap(DragItem.init), edge)
        } isTargeted: { isTargeted = $0 && !isShortcut }
        .contextMenu { menu }
    }

    @ViewBuilder private var menu: some View {
        Button("Edit…", systemImage: "pencil") { dialogs.editingFolder = folder }
        Button("New subfolder…", systemImage: "folder.badge.plus") {
            dialogs.editingFolder = Folder(parentID: folder.id, name: "", color: folder.color)
        }
        Button(folder.isPinned ? "Unpin" : "Pin", systemImage: folder.isPinned ? "pin.slash" : "pin") {
            Task { await model.library.updateFolder(folder.id) { $0.isPinned.toggle() } }
        }
        if folder.parentID != nil {
            Button("Move to top level", systemImage: "arrow.up.to.line") {
                Task { await model.library.moveFolder(folder.id, into: nil) }
            }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { dialogs.deletingFolder = folder }
    }
}
