import SwiftUI

/// Tint of the open notch's glass (Settings → Look). Smoke is the free default;
/// the others are part of Goble Pro.
enum GlassTheme: String, CaseIterable, Codable, Identifiable {
    case smoke, honey, ocean, rose, forest, grape, midnight

    var id: Self { self }

    var title: String {
        switch self {
        case .smoke: "Smoke"
        case .honey: "Honey"
        case .ocean: "Ocean"
        case .rose: "Rose"
        case .forest: "Forest"
        case .grape: "Grape"
        case .midnight: "Midnight"
        }
    }

    var isPro: Bool { self != .smoke }

    /// Base colour mixed into the glass at the user's "darkness" opacity.
    var tint: Color {
        switch self {
        case .smoke: Color(red: 14 / 255, green: 14 / 255, blue: 22 / 255)
        case .honey: Color(red: 58 / 255, green: 38 / 255, blue: 6 / 255)
        case .ocean: Color(red: 6 / 255, green: 30 / 255, blue: 58 / 255)
        case .rose: Color(red: 58 / 255, green: 10 / 255, blue: 34 / 255)
        case .forest: Color(red: 8 / 255, green: 40 / 255, blue: 24 / 255)
        case .grape: Color(red: 36 / 255, green: 14 / 255, blue: 62 / 255)
        case .midnight: Color(red: 4 / 255, green: 6 / 255, blue: 20 / 255)
        }
    }

    /// Brighter swatch for pickers.
    var swatch: Color {
        switch self {
        case .smoke: Color(red: 0.36, green: 0.36, blue: 0.42)
        case .honey: Color(red: 1, green: 0.78, blue: 0.28)
        case .ocean: Color(red: 0.2, green: 0.55, blue: 1)
        case .rose: Color(red: 1, green: 0.38, blue: 0.62)
        case .forest: Color(red: 0.2, green: 0.78, blue: 0.45)
        case .grape: Color(red: 0.62, green: 0.4, blue: 1)
        case .midnight: Color(red: 0.12, green: 0.16, blue: 0.4)
        }
    }
}
