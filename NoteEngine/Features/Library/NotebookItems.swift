import NoteEngineCore
import SwiftUI

struct NotebookCover: View {
    let notebook: NotebookManifest
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.white
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: notebook.kind == .pdf ? "doc.richtext" : "note.text")
                    .font(.title2)
                    .foregroundStyle(Color.gray.opacity(0.5))
            }
        }
        .task(id: notebook.modifiedAt) {
            if let cover = await model.thumbnails.cover(for: notebook) { image = cover }
        }
        .accessibilityHidden(true)
    }
}

struct NotebookCard: View {
    let notebook: NotebookManifest
    let match: Int?
    let isSelected: Bool
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The colour view defines the size; a landscape cover is cropped instead of stretching the card.
            Color.clear
                .aspectRatio(0.76, contentMode: .fit)
                .overlay { NotebookCover(notebook: notebook) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                        .strokeBorder(isSelected ? accent : Theme.border, lineWidth: isSelected ? 3 : 1))
                .overlay(alignment: .topTrailing) {
                    if notebook.isFavorite {
                        Image(systemName: "star.fill").foregroundStyle(Theme.warning).padding(8)
                    }
                }
                .shadow(color: Color.black.opacity(0.18), radius: 8, y: 4)
            Text(notebook.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
            NotebookCaption(notebook: notebook, match: match)
        }
        .contentShape(Rectangle())
        .hoverEffect(.lift)
    }
}

struct NotebookRow: View {
    let notebook: NotebookManifest
    let match: Int?
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Color.clear
                .frame(width: 54, height: 68)
                .overlay { NotebookCover(notebook: notebook) }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(notebook.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                NotebookCaption(notebook: notebook, match: match)
            }
            Spacer(minLength: 0)
            if notebook.isFavorite {
                Image(systemName: "star.fill").font(.footnote).foregroundStyle(Theme.warning)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).fill(isSelected ? Theme.elevated : Color.clear))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(isSelected ? Theme.border : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .hoverEffect(.highlight)
    }
}

private struct NotebookCaption: View {
    let notebook: NotebookManifest
    let match: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let deletedAt = notebook.deletedAt {
                Text("\(daysLeft(since: deletedAt)) days left")
            } else {
                Text(notebook.modifiedAt.shortDescription)
            }
            if let match {
                Text("Found on page \(match + 1)")
            } else {
                Text(notebook.pageCount == 1 ? "1 page" : "\(notebook.pageCount) pages")
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.secondaryText)
    }

    private func daysLeft(since date: Date) -> Int {
        max(Int(((WorkspaceStore.trashRetention - Date().timeIntervalSince(date)) / 86_400).rounded(.up)), 0)
    }
}

extension Date {
    /// "Today 09:20", "Yesterday 17:46", "Dec 25, 14:32"
    var shortDescription: String {
        let time = formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(self) { return "Today \(time)" }
        if Calendar.current.isDateInYesterday(self) { return "Yesterday \(time)" }
        return "\(formatted(.dateTime.month(.abbreviated).day())), \(time)"
    }
}
