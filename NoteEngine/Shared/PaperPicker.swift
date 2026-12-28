import NoteEngineCore
import SwiftUI

/// Template, colour and spacing of paper, with a live preview drawn by the page renderer's rules.
struct PaperPicker: View {
    @Binding var paper: Paper
    @Environment(\.accent) private var accent

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(PaperTemplate.allCases, id: \.self) { template in
                    Button {
                        paper.template = template
                        paper.spacing = template.defaultSpacing
                    } label: {
                        VStack(spacing: 6) {
                            PaperPreview(paper: preview(template))
                                .frame(width: 66, height: 88)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(paper.template == template ? accent : Theme.border,
                                                      lineWidth: paper.template == template ? 2 : 1))
                            Text(template.displayName).font(.caption2).foregroundStyle(Theme.text)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(paper.template == template ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        HStack(spacing: 10) {
            Text("Color")
            Spacer()
            ForEach(PaperColor.allCases, id: \.self) { choice in
                ColorDot(color: choice.color, isSelected: paper.color == choice.color, size: 26) {
                    paper.color = choice.color
                    paper.ruleColor = Paper.defaultRuleColor(on: choice.color)
                }
                .accessibilityLabel(choice.displayName)
            }
        }
        if paper.template != .blank {
            HStack {
                Text("Spacing")
                Slider(value: $paper.spacing, in: PageSize.millimetres(2)...PageSize.millimetres(12), step: PageSize.millimetres(0.5))
                Text("\(paper.spacing * 25.4 / 72, format: .number.precision(.fractionLength(1))) mm")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 60, alignment: .trailing)
            }
        }
    }

    private func preview(_ template: PaperTemplate) -> Paper {
        var preview = paper
        preview.template = template
        if template != paper.template { preview.spacing = template.defaultSpacing }
        return preview
    }
}

private struct PaperPreview: View {
    let paper: Paper

    var body: some View {
        Canvas { context, size in
            // A corner of the page at reduced size, so that rules remain distinguishable.
            let zoom = 0.45
            let area = CGRect(x: 0, y: 0, width: size.width / zoom, height: size.height / zoom)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(paper.color)))
            context.scaleBy(x: zoom, y: zoom)
            let page = PageSize(width: Double(area.width), height: Double(area.height))
            let graphics = PaperGraphics(paper: paper, size: page, clip: area)
            for group in graphics.lineGroups {
                var path = Path()
                for line in group.lines {
                    path.move(to: CGPoint(x: line.x1, y: line.y1))
                    path.addLine(to: CGPoint(x: line.x2, y: line.y2))
                }
                context.stroke(path, with: .color(Color(group.color)), lineWidth: group.width * 1.6)
            }
            var dots = Path()
            for dot in graphics.dots {
                dots.addEllipse(in: CGRect(x: dot.x - 1, y: dot.y - 1, width: 2, height: 2))
            }
            context.fill(dots, with: .color(Color(graphics.dotColor)))
        }
    }
}

struct PageSizePicker: View {
    @Binding var size: PageSize
    /// Whiteboards are chosen per notebook, not as a default for all.
    var offersBoard = false

    private enum Format: String, CaseIterable { case a4 = "A4", a3 = "A3", letter = "US Letter", board = "Whiteboard", custom = "Custom" }

    private static let standard: [(Format, PageSize)] = [(.a4, .a4), (.a3, .a3), (.letter, .usLetter), (.board, .board)]

    private var format: Format {
        Self.standard.first { $0.1 == size || $0.1.swapped == size }?.0 ?? .custom
    }

    var body: some View {
        Picker("Size", selection: Binding(get: { format }, set: select)) {
            ForEach(Format.allCases.filter { offersBoard || $0 != .board }, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if format == .board {
            Text("One large canvas of about 3.5 × 3.5 m that scrolls in all directions.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        } else if format == .custom {
            millimetres("Width", $size.width)
            millimetres("Height", $size.height)
        } else {
            Picker("Orientation", selection: Binding(get: { size.isLandscape }, set: { if $0 != size.isLandscape { size = size.swapped } })) {
                Text("Portrait").tag(false)
                Text("Landscape").tag(true)
            }
            .pickerStyle(.segmented)
        }
    }

    private func select(_ format: Format) {
        if let match = Self.standard.first(where: { $0.0 == format }) {
            size = size.isLandscape ? match.1.swapped : match.1
        } else {
            size = PageSize(width: PageSize.millimetres(200), height: PageSize.millimetres(200))
        }
    }

    private func millimetres(_ title: String, _ value: Binding<Double>) -> some View {
        Stepper(
            value: Binding(get: { (value.wrappedValue * 25.4 / 72).rounded() }, set: { value.wrappedValue = PageSize.millimetres($0) }),
            in: 50...1500, step: 10
        ) {
            Text("\(title): \(Int((value.wrappedValue * 25.4 / 72).rounded())) mm")
        }
    }
}

struct ColorDot: View {
    let color: HexColor
    let isSelected: Bool
    var size: CGFloat = 22
    let action: () -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(color))
                .overlay(Circle().strokeBorder(Theme.secondaryText.opacity(0.5), lineWidth: 1))
                .frame(width: size, height: size)
                .padding(4)
                .overlay(Circle().strokeBorder(isSelected ? accent : Color.clear, lineWidth: 2))
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Color \(color.hexString)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
