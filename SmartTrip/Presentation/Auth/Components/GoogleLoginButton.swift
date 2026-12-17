import SwiftUI

struct GoogleLoginButton: View {
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image("GoogleLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)

                Text(L10n.text("Sign in with Google"))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(
                        Color(red: 0.12, green: 0.12, blue: 0.12),
                    )
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(.white, in: Capsule())
            .tripShadow()
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.55)
    }
}
