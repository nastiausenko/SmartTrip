import SwiftUI

struct AIIconButton: View {
    let accessibilityTitle: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    private var gradient: LinearGradient {
        LinearGradient(
            colors: [
                TripStyle.blue,
                Color(red: 0.35, green: 0.35, blue: 0.95),
                Color(red: 0.72, green: 0.35, blue: 0.92),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing,
        )
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(gradient)
                .frame(width: 36, height: 36)
                .background {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(gradient.opacity(0.09))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(
                            gradient.opacity(0.18),
                            lineWidth: 1,
                        )
                }
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityTitle))
    }
}
