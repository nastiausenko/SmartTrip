import SwiftUI

struct ProfileView: View {
    let user: AuthUser
    let coordinator: AuthSessionCoordinator

    @State private var confirmingLogout = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                title

                ProfileHeaderView(user: user)

                accountSection

                preferencesSection

                storageSection

                aboutSection

                logoutSection

                if let error = coordinator.error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(alignment: .top) {
            profileBackground
        }
        .confirmationDialog(
            "Sign out?",
            isPresented: $confirmingLogout,
            titleVisibility: .visible
        ) {
            Button("Sign out", role: .destructive) {
                coordinator.signOut()
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Your local trips will be kept for your next sign-in."
            )
        }
    }

    // MARK: - Title

    private var title: some View {
        Text("Profile")
            .font(.system(size: 34, weight: .bold))
            .foregroundStyle(TripStyle.ink)
            .padding(.bottom, 4)
    }

    // MARK: - Account

    private var accountSection: some View {
        ProfileSettingsSection {
            ProfileSettingsRow(
                title: "Account",
                icon: "person.crop.circle",
                subtitle: "Signed in with Google",
                showsChevron: false
            )
        }
    }

    // MARK: - Preferences

    private var preferencesSection: some View {
        ProfileSettingsSection {
            ProfileSettingsRow(
                title: "Language",
                icon: "globe",
                subtitle: "App language",
                value: currentLanguage,
                showsChevron: false
            )
        }
    }

    // MARK: - Storage

    private var storageSection: some View {
        ProfileSettingsSection {
            ProfileSettingsRow(
                title: "Data & Storage",
                icon: "externaldrive",
                subtitle: "Trips stored on this device",
                showsChevron: false
            )

            sectionDivider

            ProfileSettingsRow(
                title: "Privacy",
                icon: "shield",
                subtitle: "Guest and account data kept separately",
                showsChevron: false
            )
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        ProfileSettingsSection {
            ProfileSettingsRow(
                title: "About SmartTrip",
                icon: "info.circle",
                subtitle: "Version \(appVersion)",
                showsChevron: false
            )
        }
    }

    // MARK: - Logout

    private var logoutSection: some View {
        ProfileSettingsSection {
            Button {
                confirmingLogout = true
            } label: {
                ProfileSettingsRow(
                    title: "Log out",
                    icon: "rectangle.portrait.and.arrow.right",
                    tint: .red,
                    isDestructive: true,
                    showsChevron: false
                )
            }
            .buttonStyle(.plain)
            .disabled(coordinator.isBusy)
        }
    }

    // MARK: - Shared

    private var sectionDivider: some View {
        Rectangle()
            .fill(TripStyle.secondary.opacity(0.12))
            .frame(height: 1)
            .padding(.leading, 64)
            .padding(.trailing, 18)
    }

    private var appVersion: String {
        Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "—"
    }

    private var currentLanguage: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"

        return Locale.current.localizedString(
            forIdentifier: code
        )?.capitalized ?? code
    }

    // MARK: - Background

    private var profileBackground: some View {
        ZStack(alignment: .top) {
            TripStyle.background

            GeometryReader { geometry in
                Image("welcome_hero")
                    .resizable()
                    .scaledToFill()
                    .frame(
                        width: geometry.size.width,
                        height: 280
                    )
                    .clipped()
                    .opacity(0.5)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.25),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            }
            .frame(height: 280)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}
