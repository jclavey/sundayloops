import SwiftUI

/// Colours sampled from the logo (see PLAN.md, Branding).
/// Blue marks selection and controls; gold marks the main action.
enum Theme {
    static let background = Color(hex: 0x26292E)
    static let panel = Color(hex: 0x1E2125)
    static let gold = Color(hex: 0xA3824C)
    static let lightGold = Color(hex: 0xF7E3B1)
    static let blue = Color(hex: 0x6F9AC1)
    static let deepBlue = Color(hex: 0x355979)
    static let text = Color(hex: 0xFDFDFC)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
