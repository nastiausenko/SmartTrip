import SwiftUI

struct WelcomeHeroView: View {
    let height: CGFloat

    var body: some View {
        GeometryReader { geometry in
            Image("welcome_hero")
                .resizable()
                .scaledToFill()
                .frame(
                    width: geometry.size.width,
                    height: geometry.size.height,
                )
                .clipped()
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}
