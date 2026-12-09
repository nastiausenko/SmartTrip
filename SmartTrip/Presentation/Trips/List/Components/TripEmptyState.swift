import SwiftUI

struct TripEmptyState: View {
    let icon: String
    let title: String
    let message: String

    var isCompact = false

    @ViewBuilder
    var body: some View {
        if isCompact {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 22))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(message).font(.system(size: 12))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(TripStyle.secondary)
            .padding(.vertical, 8)
        } else {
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
        }
    }
}
