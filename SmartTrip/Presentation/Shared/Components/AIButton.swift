import SwiftUI

struct AIButton: View {
    let accessibilityTitle: String
    let action: () -> Void
    var size: CGFloat = 44

    var body: some View {
        Button(action: action) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(TripStyle.aiGradient)
                .frame(width: size, height: size)
                .background {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(LinearGradient(
                            colors: [TripStyle.blue.opacity(0.08), Color.purple.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing,
                        ))
                }
                .contentShape(RoundedRectangle(cornerRadius: 12))
                .tripShadow()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityTitle))
    }
}
