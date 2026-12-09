import SwiftUI

struct ProfileHeaderView: View {
    let user: AuthUser

    var body: some View {
        HStack(spacing: 16) {
            avatar

            VStack(alignment: .leading, spacing: 6) {
                Text(user.displayName ?? L10n.text("SmartTrip user"))
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(TripStyle.ink)

                if let email = user.email {
                    Text(email)
                        .font(.system(size: 13))
                        .foregroundStyle(TripStyle.secondary)
                        .lineLimit(1)
                }

                Label(
                    L10n.text("Google account"),
                    systemImage: "checkmark.seal.fill",
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(TripStyle.blue)
            }

            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(
                cornerRadius: 24,
                style: .continuous,
            )
            .fill(.white.opacity(0.92))
            .shadow(
                color: TripStyle.ink.opacity(0.06),
                radius: 14,
                x: 0,
                y: 5,
            )
        }
    }

    private var avatar: some View {
        AsyncImage(url: user.photoURL) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                avatarPlaceholder
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(Circle())
    }

    private var avatarPlaceholder: some View {
        ZStack {
            TripStyle.panel

            Image(systemName: "person.fill")
                .font(.system(size: 32))
                .foregroundStyle(TripStyle.blue)
        }
    }
}
