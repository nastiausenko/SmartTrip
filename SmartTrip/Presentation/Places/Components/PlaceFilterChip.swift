import SwiftUI

struct PlaceFilterChip: View {
    let title: String
    var systemImage: String?
    var accentColor: Color = TripStyle.blue
    var usesSoftSelection = false
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(
                            isSelected && !usesSoftSelection ? .white : accentColor,
                        )
                }

                Text(title)
                    .fixedSize()
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(
                isSelected ? (usesSoftSelection ? TripStyle.blue : .white) : TripStyle.ink,
            )
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(
                isSelected ? TripStyle.blue.opacity(usesSoftSelection ? 0.10 : 1) : Color.white,
                in: Capsule(),
            )
        }
        .tripShadow()
        .buttonStyle(.plain)
        .accessibilityAddTraits(
            isSelected ? .isSelected : [],
        )
    }
}
