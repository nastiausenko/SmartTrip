import Foundation

struct AuthUser: Equatable {
    let projectID: String
    let uid: String
    let displayName: String?
    var email: String? = nil
    var photoURL: URL? = nil
}

enum AuthSession: Equatable {
    case guest
    case authenticated(AuthUser)
}

@MainActor
protocol IDTokenProvider {
    func idToken(for user: AuthUser, forceRefresh: Bool) async throws -> String
}

@MainActor
protocol AuthService: IDTokenProvider {
    func sessions() -> AsyncStream<AuthSession>
    func signInWithGoogle() async throws -> AuthUser
    func signOut() throws
    func handleURL(_ url: URL) -> Bool
}

enum AuthenticationError: LocalizedError {
    case configuration, unavailablePresenter, missingCredential, sessionChanged, network, failed

    var errorDescription: String? {
        switch self {
        case .configuration: L10n.text("Google sign-in isn't configured. You can continue as a guest.")
        case .unavailablePresenter: L10n.text("Couldn't open Google sign-in. Please try again.")
        case .missingCredential, .failed: L10n.text("Couldn't sign in. Please try again.")
        case .sessionChanged: L10n.text("Your session has changed. Please sign in again.")
        case .network: L10n.text("Couldn't connect. Check your internet connection and try again.")
        }
    }
}
