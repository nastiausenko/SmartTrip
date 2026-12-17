import FirebaseAuth
import FirebaseCore
import GoogleSignIn
import UIKit

@MainActor
final class FirebaseAuthService: AuthService {
    private let auth: Auth?
    private let projectID: String?
    private let clientID: String?
    private let presenter: () -> UIViewController?

    init(presenter: @escaping () -> UIViewController?) {
        self.presenter = presenter
        if FirebaseApp.app() == nil,
           let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
           let options = FirebaseOptions(contentsOfFile: path),
           options.bundleID == Bundle.main.bundleIdentifier
        {
            FirebaseApp.configure(options: options)
        }
        let app = FirebaseApp.app()
        auth = app.map { Auth.auth(app: $0) }
        projectID = app?.options.projectID
        clientID = app?.options.clientID
    }

    private func session(_ user: User?) -> AuthSession {
        guard let user, !user.isAnonymous, let projectID else {
            return .guest
        }

        return .authenticated(makeAuthUser(user, projectID: projectID))
    }

    func sessions() -> AsyncStream<AuthSession> {
        guard let auth else {
            return AsyncStream { $0.yield(.guest); $0.finish() }
        }
        return AsyncStream { continuation in
            let handle = auth.addStateDidChangeListener { [weak self] _, _ in
                Task { @MainActor in
                    guard let self else {
                        return
                    }
                    continuation.yield(self.session(auth.currentUser))
                }
            }
            continuation.onTermination = { _ in auth.removeStateDidChangeListener(handle) }
        }
    }

    func signInWithGoogle() async throws -> AuthUser {
        guard let auth, let clientID, let projectID else {
            throw AuthenticationError.configuration
        }
        let scheme = clientID.split(separator: ".").reversed().joined(separator: ".")
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        guard types.contains(where: { ($0["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true }) else {
            throw AuthenticationError.configuration
        }
        guard let controller = presenter() else {
            throw AuthenticationError.unavailablePresenter
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: controller)
            try Task.checkCancellation()
            guard let idToken = result.user.idToken?.tokenString else {
                throw AuthenticationError.missingCredential
            }
            let credential = GoogleAuthProvider.credential(
                withIDToken: idToken,
                accessToken: result.user.accessToken.tokenString,
            )
            let resultUser = try await auth.signIn(with: credential).user
            return makeAuthUser(resultUser, projectID: projectID)
        } catch {
            GIDSignIn.sharedInstance.signOut()
            let nsError = error as NSError
            if error is CancellationError ||
                (nsError.domain == kGIDSignInErrorDomain && nsError.code == GIDSignInError.canceled.rawValue)
            {
                throw CancellationError()
            }
            if nsError
                .domain == NSURLErrorDomain ||
                (nsError.domain == AuthErrorDomain && nsError.code == AuthErrorCode.networkError.rawValue)
            {
                throw AuthenticationError.network
            }
            if nsError.domain == AuthErrorDomain,
               [
                   AuthErrorCode.operationNotAllowed.rawValue,
                   AuthErrorCode.invalidAPIKey.rawValue,
                   AuthErrorCode.appNotAuthorized.rawValue,
               ].contains(nsError.code)
            {
                throw AuthenticationError.configuration
            }
            if let error = error as? AuthenticationError {
                throw error
            }
            throw AuthenticationError.failed
        }
    }

    func signOut() throws {
        // Keep provider credentials if Firebase sign-out fails so the old session can recover.
        try auth?.signOut()
        GIDSignIn.sharedInstance.signOut()
    }

    func idToken(for user: AuthUser, forceRefresh: Bool) async throws -> String {
        guard user.projectID == projectID, let current = auth?.currentUser, current.uid == user.uid else {
            throw AuthenticationError.sessionChanged
        }
        let token: String
        do { token = try await current.getIDToken(forcingRefresh: forceRefresh) }
        catch {
            let nsError = error as NSError
            if nsError.domain == AuthErrorDomain, nsError.code == AuthErrorCode.networkError.rawValue {
                throw AuthenticationError.network
            }
            throw AuthenticationError.sessionChanged
        }
        try Task.checkCancellation()
        guard auth?.currentUser === current else {
            throw AuthenticationError.sessionChanged
        }
        return token
    }

    func handleURL(_ url: URL) -> Bool { GIDSignIn.sharedInstance.handle(url) }

    private func makeAuthUser(_ user: User, projectID: String) -> AuthUser {
        AuthUser(
            projectID: projectID,
            uid: user.uid,
            displayName: user.displayName,
            email: user.email,
            photoURL: user.photoURL,
        )
    }
}
