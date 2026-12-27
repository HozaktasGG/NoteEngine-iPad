import SwiftUI

/// Square icon button used in every toolbar. 36 pt visible, 44 pt touch target.
struct IconButton: View {
    let title: String
    let systemImage: String
    var isSelected = false
    var tint: Color?
    let action: () -> Void

    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(foreground)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .fill(isSelected ? accent.opacity(0.2) : Color.clear))
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var foreground: Color {
        guard isEnabled else { return Theme.secondaryText.opacity(0.4) }
        return tint ?? (isSelected ? accent : Theme.text)
    }
}

/// Label of a menu in a toolbar, with the same size and touch target as `IconButton`.
struct MenuIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Theme.text)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle().inset(by: -4))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .fill(accent.opacity(configuration.isPressed ? 0.75 : 1)))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .fill(configuration.isPressed ? Theme.hover : Theme.elevated))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1))
    }
}

struct EmptyState: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.secondaryText)
            Text(title).font(.headline).foregroundStyle(Theme.text)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: 340)
    }
}

struct ToolbarDivider: View {
    var body: some View {
        Rectangle().fill(Theme.border).frame(width: 1, height: 22).padding(.horizontal, 4)
    }
}

/// The brand mark: a folded page formed by two facets.
struct LogoMark: View {
    var body: some View {
        ZStack {
            Facet(points: [CGPoint(x: 0.08, y: 0.30), CGPoint(x: 0.52, y: 0.05), CGPoint(x: 0.52, y: 0.62), CGPoint(x: 0.08, y: 0.92)])
                .fill(Color(red: 0.39, green: 0.55, blue: 1))
            Facet(points: [CGPoint(x: 0.48, y: 0.38), CGPoint(x: 0.92, y: 0.08), CGPoint(x: 0.92, y: 0.70), CGPoint(x: 0.48, y: 0.95)])
                .fill(Color(red: 0.55, green: 0.46, blue: 1).opacity(0.92))
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }

    private struct Facet: Shape {
        let points: [CGPoint]

        func path(in rect: CGRect) -> Path {
            Path { path in
                path.addLines(points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
                path.closeSubpath()
            }
        }
    }
}

/// A thin draggable divider that resizes the panel on its left.
struct PanelResizer: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(width: 1)
            .overlay(
                Color.clear
                    .frame(width: 16)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { value in
                                let start = startWidth ?? width
                                startWidth = start
                                width = min(max(start + Double(value.translation.width), range.lowerBound), range.upperBound)
                            }
                            .onEnded { _ in startWidth = nil }))
            .accessibilityHidden(true)
    }
}
