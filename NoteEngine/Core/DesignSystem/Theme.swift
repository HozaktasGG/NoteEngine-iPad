import NoteEngineCore
import SwiftUI
import UIKit

/// Colour tokens. Views use these names, never literal colours, so both themes stay in step.
enum Theme {
    static let background = dynamic(dark: 0x101117, light: 0xEEF0F6)
    static let secondaryBackground = dynamic(dark: 0x171923, light: 0xF6F7FB)
    static let sidebar = dynamic(dark: 0x1B1D28, light: 0xFBFBFE)
    static let elevated = dynamic(dark: 0x222532, light: 0xFFFFFF)
    static let hover = dynamic(dark: 0x2B2E3E, light: 0xE6E8F2)
    static let text = dynamic(dark: 0xF5F5F7, light: 0x16171D)
    static let secondaryText = dynamic(dark: 0xA0A3B1, light: 0x5C6070)
    static let border = dynamic(dark: 0x303342, light: 0xD9DCE7)
    static let success = dynamic(dark: 0x48D597, light: 0x1E9E66)
    static let warning = dynamic(dark: 0xF5B942, light: 0xB97A00)
    static let error = dynamic(dark: 0xF06470, light: 0xCC3344)

    enum Radius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 10
        static let large: CGFloat = 14
    }

    private static func dynamic(dark: UInt32, light: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(HexColor(rgb: traits.userInterfaceStyle == .dark ? dark : light))
        })
    }
}

extension UIColor {
    convenience init(_ color: HexColor) {
        self.init(
            red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255, alpha: CGFloat(color.alpha) / 255)
    }
}

extension Color {
    init(_ color: HexColor) { self.init(uiColor: UIColor(color)) }
}

extension HexColor {
    /// Converts a picked colour to sRGB, clamping wide-gamut values.
    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        self.init(red: byte(red), green: byte(green), blue: byte(blue), alpha: byte(alpha))
    }
}

private struct AccentKey: EnvironmentKey {
    static let defaultValue = Color(HexColor(rgb: 0x8B75FF))
}

extension EnvironmentValues {
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}
