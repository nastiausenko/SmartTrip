import SwiftUI

struct ProfileSettingsSection<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background {
            RoundedRectangle(
                cornerRadius: 22,
                style: .continuous,
            )
            .fill(.white)
            .shadow(
                color: TripStyle.ink.opacity(0.04),
                radius: 12,
                x: 0,
                y: 4,
            )
        }
    }
}
