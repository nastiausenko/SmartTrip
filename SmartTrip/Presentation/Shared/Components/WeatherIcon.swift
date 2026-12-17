import SwiftUI

struct WeatherIcon: View {
    let condition: Double?
    var size: CGFloat = 24

    private let sunColor = Color(
        red: 1.0,
        green: 0.72,
        blue: 0.18,
    )

    var body: some View {
        Image(systemName: WeatherDisplay.icon(condition))
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                condition == 0 ? sunColor : TripStyle.blue,
                sunColor,
            )
            .font(.system(size: size))
    }
}
