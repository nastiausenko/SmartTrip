import SwiftUI

struct TripStatusBadge: View {
    let status: TripStatus
    let title: String
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
            }

            Text(title)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(status.color)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(status.backgroundColor, in: Capsule())
    }
}
