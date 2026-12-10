import SwiftUI

enum TripStyle {
    static let pageTitleFont = Font.system(size: 27, weight: .bold)
    static let pageSubtitleFont = Font.system(size: 14, weight: .medium)
    static let pageMetadataFont = Font.system(size: 14)

    static let background = Color(red: 0.96, green: 0.98, blue: 1)
    static let panel = Color(red: 0.92, green: 0.96, blue: 1)
    static let ink = Color(red: 0.04, green: 0.07, blue: 0.18)
    static let secondary = Color(red: 0.44, green: 0.52, blue: 0.67)
    static let selectedDayBackground = Color(red: 227.0 / 255, green: 242.0 / 255, blue: 253.0 / 255)
    static let selectedDayText = Color(red: 0.02, green: 0.39, blue: 0.61)
    static let selectedDayAccent = Color(red: 0, green: 159.0 / 255, blue: 232.0 / 255)
    static let blue = Color(red: 0.16, green: 0.58, blue: 0.94)

    static let expenseActualText = Color(red: 57.0 / 255, green: 123.0 / 255, blue: 101.0 / 255)
    static let expenseActualBackground = Color(red: 228.0 / 255, green: 242.0 / 255, blue: 236.0 / 255)
    static let expensePlannedText = Color(red: 121.0 / 255, green: 84.0 / 255, blue: 179.0 / 255)
    static let expensePlannedBackground = Color(red: 240.0 / 255, green: 234.0 / 255, blue: 248.0 / 255)

    enum ExpenseCategoryPalette {
        static let accommodation = Color(red: 98.0 / 255, green: 181.0 / 255, blue: 232.0 / 255)
        static let accommodationBackground = Color(red: 231.0 / 255, green: 243.0 / 255, blue: 252.0 / 255)
        static let transport = Color(red: 101.0 / 255, green: 137.0 / 255, blue: 207.0 / 255)
        static let transportBackground = Color(red: 234.0 / 255, green: 240.0 / 255, blue: 250.0 / 255)
        static let food = Color(red: 101.0 / 255, green: 181.0 / 255, blue: 164.0 / 255)
        static let foodBackground = Color(red: 231.0 / 255, green: 244.0 / 255, blue: 240.0 / 255)
        static let activities = Color(red: 165.0 / 255, green: 139.0 / 255, blue: 216.0 / 255)
        static let activitiesBackground = Color(red: 240.0 / 255, green: 234.0 / 255, blue: 249.0 / 255)
        static let shopping = Color(red: 229.0 / 255, green: 170.0 / 255, blue: 128.0 / 255)
        static let shoppingBackground = Color(red: 252.0 / 255, green: 240.0 / 255, blue: 231.0 / 255)
        static let other = Color(red: 155.0 / 255, green: 170.0 / 255, blue: 192.0 / 255)
        static let otherBackground = Color(red: 237.0 / 255, green: 241.0 / 255, blue: 246.0 / 255)
    }

    static let aiGradient = LinearGradient(
        colors: [blue, .purple],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let weatherGradient = LinearGradient(
        colors: [panel, blue.opacity(0.12), .white.opacity(0.95)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    struct Shadow {
        let color: Color
        let radius: CGFloat
        let y: CGFloat

        static let surface = Shadow(color: TripStyle.blue.opacity(0.05), radius: 7, y: 3)
        static let raised = Shadow(color: TripStyle.blue.opacity(0.09), radius: 7, y: 3)
        static let weather = Shadow(color: TripStyle.blue.opacity(0.03), radius: 3, y: 2)
        static let selectedWeather = Shadow(color: TripStyle.blue.opacity(0.05), radius: 4, y: 2)
        static let mapMarker = Shadow(color: TripStyle.ink.opacity(0.09), radius: 2, y: 1)
    }
}

extension View {
    func tripShadow(_ style: TripStyle.Shadow = .surface) -> some View {
        shadow(color: style.color, radius: style.radius, x: 0, y: style.y)
    }
}
