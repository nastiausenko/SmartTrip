import SwiftUI

struct AccountAccessView: View {
    let coordinator: AuthSessionCoordinator

    var body: some View {
        if case let .active(.authenticated(user)) = coordinator.state {
            ProfileView(
                user: user,
                coordinator: coordinator,
            )
        } else {
            VStack(spacing: 0) {
                SignInView(coordinator: coordinator)
                AppLanguagePicker().pickerStyle(.menu).padding()
            }
        }
    }
}
