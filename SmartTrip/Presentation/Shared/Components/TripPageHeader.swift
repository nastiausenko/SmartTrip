import SwiftUI

struct TripHeaderIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(TripStyle.ink)
            .frame(width: 44, height: 44)
            .background(.white.opacity(0.9), in: Circle())
            .contentShape(Circle())
    }
}

struct TripPageHeader<Actions: View>: View {
    @Environment(\.dismiss) private var dismiss
    var title: String? = nil
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                TripHeaderIcon(systemName: "arrow.left")
            }
            .accessibilityLabel(L10n.text("Back"))

            if let title {
                Text(title)
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(TripStyle.ink)
            }
            Spacer(minLength: 0)
            actions()
        }
        .buttonStyle(.plain)
        .tint(TripStyle.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }
}
