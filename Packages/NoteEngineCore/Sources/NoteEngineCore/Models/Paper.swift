import Foundation

/// A size in PDF points (1/72 inch).
public struct PageSize: Hashable, Sendable, Codable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public static let a4 = PageSize(width: 595.28, height: 841.89)
    public static let a3 = PageSize(width: 841.89, height: 1190.55)
    public static let usLetter = PageSize(width: 612, height: 792)

    /// A whiteboard: about 3.5 × 3.5 metres, so large that its edges do not matter.
    public static let board = PageSize(width: 10_000, height: 10_000)
    public var isBoard: Bool { self == .board }

    public var swapped: PageSize { PageSize(width: height, height: width) }
    public var isLandscape: Bool { width > height }
    public var isValid: Bool {
        width.isFinite && height.isFinite && width >= 36 && height >= 36 && width <= 14_400 && height <= 14_400
    }

    public static func millimetres(_ value: Double) -> Double { value * 72 / 25.4 }
}

public enum PaperTemplate: String, Hashable, Sendable, Codable, CaseIterable {
    case blank, lined, squared, engineering, dotted, isometric, cornell

    public var displayName: String {
        switch self {
        case .blank: "Blank"
        case .lined: "Lined"
        case .squared: "Squared"
        case .engineering: "Engineering"
        case .dotted: "Dot grid"
        case .isometric: "Isometric"
        case .cornell: "Cornell"
        }
    }

    /// Default rule spacing in points.
    public var defaultSpacing: Double {
        switch self {
        case .lined, .cornell: PageSize.millimetres(8)
        case .engineering: PageSize.millimetres(2)
        case .blank, .squared, .dotted, .isometric: PageSize.millimetres(5)
        }
    }
}

public struct Paper: Hashable, Sendable, Codable {
    public var template: PaperTemplate
    public var color: HexColor
    public var ruleColor: HexColor
    /// Distance between neighbouring rules, in points.
    public var spacing: Double
    public var lineWidth: Double

    public init(
        template: PaperTemplate = .squared,
        color: HexColor = PaperColor.white.color,
        ruleColor: HexColor? = nil,
        spacing: Double? = nil,
        lineWidth: Double = 0.5
    ) {
        self.template = template
        self.color = color
        self.ruleColor = ruleColor ?? Paper.defaultRuleColor(on: color)
        self.spacing = spacing ?? template.defaultSpacing
        self.lineWidth = lineWidth
    }

    public static func defaultRuleColor(on color: HexColor) -> HexColor {
        color.luminance > 0.5 ? HexColor(rgb: 0x9AA6D8).withOpacity(0.45) : HexColor(rgb: 0xA9B2E0).withOpacity(0.24)
    }
}

/// Built-in paper colours. Independent of the app theme by design.
public enum PaperColor: String, CaseIterable, Sendable {
    case white, ivory, grey, dark, black

    public var color: HexColor {
        switch self {
        case .white: HexColor(rgb: 0xFDFDFF)
        case .ivory: HexColor(rgb: 0xFBF6E9)
        case .grey: HexColor(rgb: 0xE9EAEE)
        case .dark: HexColor(rgb: 0x1E2029)
        case .black: HexColor(rgb: 0x000000)
        }
    }

    public var displayName: String { rawValue.capitalized }
}
