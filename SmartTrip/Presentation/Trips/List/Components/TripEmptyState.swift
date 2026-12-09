import SwiftUI

struct TripEmptyState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .padding(.bottom, 4)

            Text(title)
                .font(.system(size: 15, weight: .semibold))

            Text(message)
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(TripStyle.secondary)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 24)
        .background(TripStyle.panel.opacity(0.7), in: RoundedRectangle(cornerRadius: 18)).tripShadow()
    }
}
