import NoteEngineCore
import SwiftUI

/// Limits what the selection tool picks up.
struct SelectionOptions: View {
    @Binding var filter: SelectionFilter
    /// Ink colours that exist on the page.
    let colors: [HexColor]
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Selection").font(.headline)
            Text("Draw a loop around something or tap it.").font(.footnote).foregroundStyle(Theme.secondaryText)
            // One of the two always stays on, or nothing could be selected.
            Toggle("Handwriting", isOn: Binding(get: { filter.includesInk }, set: { filter.includesInk = $0; if !$0 { filter.includesObjects = true } }))
            Toggle("Objects", isOn: Binding(get: { filter.includesObjects }, set: { filter.includesObjects = $0; if !$0 { filter.includesInk = true } }))
            Toggle("All layers", isOn: $filter.includesAllLayers)
            if filter.includesInk && !colors.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Handwriting color").font(.footnote.weight(.medium))
                    HStack(spacing: 10) {
                        Button("Any") { filter.inkColor = nil }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(filter.inkColor == nil ? accent : Theme.secondaryText)
                        ForEach(colors.prefix(7), id: \.self) { color in
                            ColorDot(color: color, isSelected: filter.inkColor == color, size: 24) {
                                filter.inkColor = filter.inkColor == color ? nil : color
                                if filter.inkColor != nil { filter.includesObjects = false }
                            }
                        }
                    }
                }
            }
            if !filter.isDefault { Button("Reset filter") { filter = SelectionFilter() }.font(.footnote.weight(.semibold)) }
        }
        .padding(18)
        .frame(width: 310)
    }
}
