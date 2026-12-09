import Foundation
import Observation

@MainActor
@Observable
final class AuthSessionCoordinator {
    enum State: Equatable { case restoring, welcome, active(AuthSession), switching }
    private(set) var state: State = .restoring
    private(set) var error: String?
    private(set) var isBusy = false
    let dataSession: LocalDataSession
    private let auth: any AuthService
    private let preferences: UserDefaults
    @ObservationIgnored private var observation: Task<Void, Never>?
    private var current: AuthSession = .guest

    init(auth: any AuthService, dataSession: LocalDataSession, preferences: UserDefaults = .standard) {
        self.auth = auth
        self.dataSession = dataSession
        self.preferences = preferences
    }

    func start() {
        guard observation == nil else {
            return
        }
        let sessions = auth.sessions()
        observation = Task { [weak self] in
            for await session in sessions {
                guard !Task.isCancelled, let self else {
                    return
                }
                guard !isBusy else {
                    continue
                }
                if state == .restoring, session == .guest, !preferences.bool(forKey: "continueAsGuest") {
                    state = .welcome
                } else if current != session || state == .restoring {
                    activate(session)
                }
            }
        }
    }

    func continueAsGuest() {
        guard !isBusy, current == .guest else {
            return
        }
        preferences.set(true, forKey: "continueAsGuest")
        error = nil
        activate(.guest)
    }

    func signIn() async {
        guard !isBusy else {
            return
        }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do { try await activate(.authenticated(auth.signInWithGoogle())) }
        catch is CancellationError {}
        catch { self.error = L10n.error(error) }
    }

    func signOut() {
        guard !isBusy else {
            return
        }
        isBusy = true
        error = nil
        state = .switching
        dataSession.close()
        defer { isBusy = false }
        do {
            try auth.signOut()
            preferences.set(true, forKey: "continueAsGuest")
            activate(.guest)
        } catch {
            activate(current)
            self.error = L10n.text("Couldn't sign out. Please try again.")
        }
    }

    private func activate(_ session: AuthSession) {
        error = nil
        state = .switching
        current = session
        let scope: LocalDataScope = switch session {
        case .guest: .guest
        case let .authenticated(user): .account(projectID: user.projectID, uid: user.uid)
        }
        dataSession.switchStore(to: scope)
        state = .active(session)
    }

    func handleURL(_ url: URL) { _ = auth.handleURL(url) }

    deinit { observation?.cancel() }
}
