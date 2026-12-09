import SwiftUI

struct TripCardPill: ViewModifier {
    var color: Color = .white
    var opacity: Double = 0.9
    var weight: Font.Weight = .semibold
    var horizontalPadding: CGFloat = 13

    func body(content: Content) -> some View {
        content
            .font(.system(size: 13, weight: weight))
            .padding(.horizontal, horizontalPadding)
            .frame(height: 34)
            .background(color.opacity(opacity), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1) }
    }
}
