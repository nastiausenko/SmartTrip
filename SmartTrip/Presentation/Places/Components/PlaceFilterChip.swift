import SwiftUI

struct PlaceFilterChip: View {
    let title: String
    var systemImage: String? = nil
    var accentColor: Color = TripStyle.blue
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(
                            isSelected ? .white : accentColor
                        )
                }

                Text(title)
                    .fixedSize()
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(
                isSelected ? .white : TripStyle.ink
            )
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(
                isSelected ? TripStyle.blue : Color.white,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(
            isSelected ? .isSelected : []
        )
    }
}
