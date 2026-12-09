@testable import SmartTrip
import XCTest

@MainActor
final class AuthSessionCoordinatorTests: XCTestCase {
    private let user = AuthUser(projectID: "test", uid: "account-A", displayName: "Traveler")

    private func fixture() throws -> (AuthSessionCoordinator, MockAuthService, URL, UserDefaults) {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let factory = LocalStoreFactory(root: root, legacyURL: root.appending(path: "absent.store"))
        let auth = MockAuthService()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        return (
            AuthSessionCoordinator(auth: auth, dataSession: LocalDataSession(factory: factory), preferences: defaults),
            auth,
            root,
            defaults,
        )
    }

    private func waitForState(_ coordinator: AuthSessionCoordinator, _ state: AuthSessionCoordinator.State) async {
        for _ in 0 ..< 200 {
            if coordinator.state == state {
                return
            }
            await Task.yield()
        }
        XCTAssertEqual(coordinator.state, state)
    }

    func testRestoreUIDOpensOnlyAccountStoreAndLogoutRetainsData() async throws {
        let (coordinator, auth, root, _) = try fixture()
        defer { auth.finish(); try? FileManager.default.removeItem(at: root) }
        coordinator.start()
        auth.emit(.authenticated(user))
        await waitForState(coordinator, .active(.authenticated(user)))
        let account = try XCTUnwrap(coordinator.dataSession.dependencies).tripRepository
        try account.save(TripPlan(name: "Private A"))
        coordinator.signOut()
        XCTAssertEqual(coordinator.state, .active(.guest))
        XCTAssertTrue(try XCTUnwrap(coordinator.dataSession.dependencies).tripRepository.fetchTrips().isEmpty)
        XCTAssertThrowsError(try account.fetchTrips())
        auth.loginResult = .success(user)
        await coordinator.signIn()
        XCTAssertEqual(try coordinator.dataSession.dependencies?.tripRepository.fetchTrips().map(\.name), ["Private A"])
    }

    func testFirstLaunchGuestChoiceAndCancelledLoginPreserveGuestRepository() async throws {
        let (coordinator, auth, root, preferences) = try fixture()
        defer { auth.finish(); try? FileManager.default.removeItem(at: root) }
        coordinator.start()
        auth.emit(.guest)
        await waitForState(coordinator, .welcome)
        XCTAssertNil(coordinator.dataSession.dependencies)
        coordinator.continueAsGuest()
        XCTAssertTrue(preferences.bool(forKey: "continueAsGuest"))
        let identity = coordinator.dataSession.identity
        auth.loginResult = .failure(CancellationError())
        await coordinator.signIn()
        XCTAssertEqual(coordinator.dataSession.identity, identity)
        XCTAssertEqual(coordinator.state, .active(.guest))
        XCTAssertNil(coordinator.error)
    }

    func testRememberedGuestRestoresWithoutOpeningLoginScreen() async throws {
        let (coordinator, auth, root, preferences) = try fixture()
        defer { auth.finish(); try? FileManager.default.removeItem(at: root) }
        preferences.set(true, forKey: "continueAsGuest")
        coordinator.start()
        auth.emit(.guest)
        await waitForState(coordinator, .active(.guest))
        XCTAssertNotNil(coordinator.dataSession.dependencies)
    }

    func testFailedLoginAndFailedLogoutKeepCorrectStore() async throws {
        let (coordinator, auth, root, _) = try fixture()
        defer { auth.finish(); try? FileManager.default.removeItem(at: root) }
        coordinator.continueAsGuest()
        auth.loginResult = .failure(AuthenticationError.network)
        await coordinator.signIn()
        XCTAssertEqual(coordinator.state, .active(.guest))
        XCTAssertNotNil(coordinator.error)
        auth.loginResult = .success(user)
        await coordinator.signIn()
        let repository = try XCTUnwrap(coordinator.dataSession.dependencies).tripRepository
        try repository.save(TripPlan(name: "Keep me"))
        auth.logoutError = AuthenticationError.failed
        coordinator.signOut()
        XCTAssertEqual(coordinator.state, .active(.authenticated(user)))
        XCTAssertEqual(try coordinator.dataSession.dependencies?.tripRepository.fetchTrips().map(\.name), ["Keep me"])
        XCTAssertNotNil(coordinator.error)
    }

    func testAuthListenerSwitchesAccountsWithoutMerge() async throws {
        let (coordinator, auth, root, _) = try fixture()
        defer { auth.finish(); try? FileManager.default.removeItem(at: root) }
        coordinator.start()
        auth.emit(.authenticated(user))
        await waitForState(coordinator, .active(.authenticated(user)))
        let repository = try XCTUnwrap(coordinator.dataSession.dependencies).tripRepository
        try repository.save(TripPlan(name: "A"))
        let b = AuthUser(projectID: "test", uid: "B", displayName: nil)
        auth.emit(.authenticated(b))
        await waitForState(coordinator, .active(.authenticated(b)))
        XCTAssertThrowsError(try repository.fetchTrips())
        XCTAssertTrue(try XCTUnwrap(coordinator.dataSession.dependencies).tripRepository.fetchTrips().isEmpty)
    }
}

@MainActor
private final class MockAuthService: AuthService {
    private var continuation: AsyncStream<AuthSession>.Continuation?
    var loginResult: Result<AuthUser, Error> = .failure(AuthenticationError.failed)
    var logoutError: Error?
    func sessions() -> AsyncStream<AuthSession> { AsyncStream { continuation = $0 } }
    func emit(_ session: AuthSession) { continuation?.yield(session) }
    func finish() { continuation?.finish() }
    func signInWithGoogle() async throws -> AuthUser { try loginResult.get() }
    func signOut() throws {
        if let logoutError {
            throw logoutError
        }
    }

    func idToken(for _: AuthUser, forceRefresh _: Bool) async throws -> String { "mock-token" }
    func handleURL(_: URL) -> Bool { true }
}
