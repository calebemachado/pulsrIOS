import SwiftUI

// Kept apart from Theme.swift so the widget extension can share the palette without the rest of the theme.

enum Palette {
    /// The app's mint (Theme.green), also the Live Activity accent.
    static let mint = Color.adaptive(0x0DB877, 0x2EF2A0)
}

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(iOS)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
        #else
        return Color(hex: dark)
        #endif
    }

    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}
