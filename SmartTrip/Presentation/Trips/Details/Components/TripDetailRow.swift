import SwiftUI

struct TripDetailRow: View {
    let title: String
    let subtitle: String
    let icon: String
    var contentPadding: CGFloat = 16

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 23))
                .foregroundStyle(TripStyle.blue)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TripStyle.ink)

                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(TripStyle.secondary)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TripStyle.secondary)
        }
        .padding(contentPadding)
        .contentShape(Rectangle())
    }
}
