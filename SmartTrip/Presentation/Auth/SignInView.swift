import SwiftUI
import GoogleSignIn
import UIKit

struct SignInView: View {
    let coordinator: AuthSessionCoordinator

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "airplane.departure")
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(TripStyle.blue)
                    .padding(.top, 64)
                VStack(spacing: 12) {
                    Text("Your next trip starts here")
                        .font(.largeTitle.bold())
                    Text("Plan your journeys with SmartTrip.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 16) {
                    GoogleLoginButton(isEnabled: !coordinator.isBusy) {
                        Task { await coordinator.signIn() }
                    }
                    .frame(height: 48)
                    if coordinator.isBusy { ProgressView("Signing in…") }
                    Button("Continue as guest", action: coordinator.continueAsGuest)
                        .frame(minHeight: 44)
                }
                .disabled(coordinator.isBusy)
                if let error = coordinator.error {
                    Text(error).font(.callout).foregroundStyle(.red).accessibilityAddTraits(.updatesFrequently)
                }
                Text("Trips stay on this device. Signing in opens a separate local library; guest trips stay in guest mode. Cloud sync is not enabled.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(28)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .tint(TripStyle.blue)
    }
}

struct AccountAccessView: View {
    let coordinator: AuthSessionCoordinator
    @State private var confirmingLogout = false

    var body: some View {
        if case let .active(.authenticated(user)) = coordinator.state {
            VStack(spacing: 20) {
                Image(systemName: "person.crop.circle").font(.system(size: 52)).foregroundStyle(TripStyle.blue)
                Text(user.displayName ?? "Signed in").font(.title2.bold())
                Text("Your trips are stored on this device.").foregroundStyle(.secondary)
                Button("Sign out", role: .destructive) { confirmingLogout = true }
                    .buttonStyle(.bordered).disabled(coordinator.isBusy)
                if let error = coordinator.error { Text(error).foregroundStyle(.red) }
            }
            .padding()
            .confirmationDialog("Sign out? Your local trips will be kept for your next sign-in.", isPresented: $confirmingLogout, titleVisibility: .visible) {
                Button("Sign out", role: .destructive, action: coordinator.signOut)
            }
        } else {
            SignInView(coordinator: coordinator)
        }
    }
}

private struct GoogleLoginButton: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let isEnabled: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> GIDSignInButton {
        let button = GIDSignInButton()
        button.style = .wide
        button.addTarget(context.coordinator, action: #selector(Coordinator.signIn), for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: GIDSignInButton, context: Context) {
        button.colorScheme = colorScheme == .dark ? .dark : .light
        button.isEnabled = isEnabled
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func signIn() { action() }
    }
}
