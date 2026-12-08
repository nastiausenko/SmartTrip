import SwiftUI
import GoogleSignIn
import UIKit

struct SignInView: View {
    let coordinator: AuthSessionCoordinator

    var body: some View {
        GeometryReader { geometry in
            let heroHeight = min(
                geometry.size.height * 0.42,
                380
            )

            ScrollView {
                VStack(spacing: 0) {
                    WelcomeHeroView(height: heroHeight)

                    welcomeContent
                        .frame(
                            minHeight: max(
                                0,
                                geometry.size.height - heroHeight + 36
                            )
                        )
                        .padding(.top, -36)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .ignoresSafeArea(edges: .top)
        .background(TripStyle.background.ignoresSafeArea())
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .preferredColorScheme(.light)
    }

    private var welcomeContent: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                appIcon
                    .padding(.top, -8)

                introduction
            }

            authenticationActions

            privacyNote

            Spacer(minLength: 70)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            ZStack(alignment: .bottom) {
                TripStyle.background
                mountainsDecoration
            }
            .clipShape(WelcomeWaveShape())
        }
    }

    // MARK: - Welcome icon

    private var appIcon: some View {
        Image("SmartTripLogo")
            .resizable()
            .scaledToFit()
            .frame(width: 72, height: 72)
            .clipShape(
                RoundedRectangle(
                    cornerRadius: 19,
                    style: .continuous
                )
            )
            .overlay {
                RoundedRectangle(
                    cornerRadius: 19,
                    style: .continuous
                )
                .strokeBorder(.white.opacity(0.35), lineWidth: 1)
            }
            .shadow(
                color: TripStyle.blue.opacity(0.28),
                radius: 16,
                x: 0,
                y: 8
            )
            .shadow(
                color: .black.opacity(0.08),
                radius: 4,
                x: 0,
                y: 2
            )
    }

    // MARK: - Introduction

    private var introduction: some View {
        VStack(spacing: 8) {
            (
                Text("Smart")
                    .foregroundStyle(TripStyle.ink)
                +
                Text("Trip")
                    .foregroundStyle(TripStyle.blue)
            )
            .font(.system(size: 38, weight: .bold))
            .tracking(-1.5)

            Text("Your next trip starts here")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(TripStyle.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Authentication

    private var authenticationActions: some View {
        VStack(spacing: 16) {
            GoogleLoginButton(
                isEnabled: !coordinator.isBusy
            ) {
                Task {
                    await coordinator.signIn()
                }
            }

//            orDivider

            guestButton

            if coordinator.isBusy {
                ProgressView("Signing in…")
                    .font(.footnote)
            }

            if let error = coordinator.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.top, 6)
        .disabled(coordinator.isBusy)
    }

    private var orDivider: some View {
        HStack(spacing: 14) {
            Rectangle()
                .fill(TripStyle.secondary.opacity(0.2))
                .frame(height: 1)

            Text("or")
                .font(.system(size: 14))
                .foregroundStyle(TripStyle.secondary)

            Rectangle()
                .fill(TripStyle.secondary.opacity(0.2))
                .frame(height: 1)
        }
        .padding(.horizontal, 24)
    }

    private var guestButton: some View {
        Button(action: coordinator.continueAsGuest) {
            Label("Continue as guest", systemImage: "person")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(TripStyle.blue)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(
                    TripStyle.blue.opacity(0.12),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Privacy

    private var privacyNote: some View {
        Text("Trips are stored on this device.\nGuest and account trips are kept separately.")
            .font(.system(size: 11))
            .foregroundStyle(TripStyle.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
    }
    // MARK: - Decoration

    private var mountainsDecoration: some View {
        Image("welcome_mountains")
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.35),
                        .init(color: .black, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
