import SwiftUI

enum TripStyle {
    static let background = Color(red: 0.96, green: 0.98, blue: 1)
    static let panel = Color(red: 0.92, green: 0.96, blue: 1)
    static let ink = Color(red: 0.04, green: 0.07, blue: 0.18)
    static let secondary = Color(red: 0.44, green: 0.52, blue: 0.67)
    static let blue = Color(red: 0.16, green: 0.58, blue: 0.94)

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

        static let surface = Shadow(color: TripStyle.blue.opacity(0.10), radius: 10, y: 5)
        static let raised = Shadow(color: TripStyle.blue.opacity(0.18), radius: 10, y: 5)
        static let weather = Shadow(color: TripStyle.blue.opacity(0.06), radius: 4, y: 2)
        static let selectedWeather = Shadow(color: TripStyle.blue.opacity(0.10), radius: 6, y: 3)
        static let mapMarker = Shadow(color: TripStyle.ink.opacity(0.18), radius: 2, y: 1)
    }
}

extension View {
    func tripShadow(_ style: TripStyle.Shadow = .surface) -> some View {
        shadow(color: style.color, radius: style.radius, x: 0, y: style.y)
    }
}
