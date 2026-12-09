@testable import SmartTrip
import XCTest

@MainActor
final class BackendAuthorizationTests: XCTestCase {
    func testFirebaseUsesScopedUserAndRefreshFlagWithoutImplicitDevFallback() async throws {
        let provider = Provider()
        let authorization = BackendAuthorization(
            scope: .account(projectID: "project", uid: "A"),
            configuration: BackendConfiguration(baseURL: "https://api.example.com"),
            provider: provider,
            environment: ["SMARTTRIP_BACKEND_BEARER_TOKEN": "dev-token"],
        )
        let token = try await authorization.token(forceRefresh: true)
        XCTAssertEqual(token, "firebase-id-token")
        XCTAssertEqual(provider.user?.uid, "A")
        XCTAssertEqual(provider.user?.projectID, "project")
        XCTAssertEqual(provider.refreshed, true)
    }

    func testGuestCannotGetTokenEvenInExplicitLocalMode() async throws {
        let provider = Provider()
        let authorization = BackendAuthorization(
            scope: .guest,
            configuration: BackendConfiguration(baseURL: "http://127.0.0.1:5080"),
            provider: provider,
            environment: [
                "SMARTTRIP_BACKEND_AUTH_MODE": "LocalDevelopment",
                "SMARTTRIP_BACKEND_BEARER_TOKEN": "dev",
            ],
        )
        let token = try await authorization.token(forceRefresh: false)
        XCTAssertNil(token)
        XCTAssertNil(provider.user)
        do {
            _ = try await SignInRequiredPackingService().generate(
                for: TripPlan(name: "Guest"),
                language: "uk",
                activities: [],
                calendar: .current,
            )
            XCTFail("Guest AI accepted")
        } catch { XCTAssertEqual(error as? PackingListGenerationError, .accessDenied) }
    }

    func testFirebaseRefusesHTTPAndLocalModeRefusesRemoteHost() async throws {
        for (url, mode) in [("http://127.0.0.1:5080", "Firebase"), ("https://api.example.com", "LocalDevelopment")] {
            let authorization = BackendAuthorization(
                scope: .account(projectID: "p", uid: "A"),
                configuration: BackendConfiguration(baseURL: url),
                provider: Provider(),
                environment: [
                    "SMARTTRIP_BACKEND_AUTH_MODE": mode,
                    "SMARTTRIP_BACKEND_BEARER_TOKEN": "dev",
                ],
            )
            do { _ = try await authorization.token(forceRefresh: false); XCTFail("Unsafe mode accepted") }
            catch {
                guard case BackendHTTPError.invalidConfiguration = error else {
                    return XCTFail("Unexpected error")
                }
            }
        }
    }

    #if DEBUG
        func testExplicitLocalModeUsesOnlyDevelopmentToken() async throws {
            let provider = Provider()
            let authorization = BackendAuthorization(
                scope: .account(projectID: "p", uid: "A"),
                configuration: BackendConfiguration(baseURL: "http://127.0.0.1:5080"),
                provider: provider,
                environment: [
                    "SMARTTRIP_BACKEND_AUTH_MODE": "LocalDevelopment",
                    "SMARTTRIP_BACKEND_BEARER_TOKEN": "dev",
                ],
            )
            let token = try await authorization.token(forceRefresh: false)
            XCTAssertEqual(token, "dev")
            XCTAssertNil(provider.user)
        }
    #endif

    private final class Provider: IDTokenProvider {
        var user: AuthUser?
        var refreshed = false
        func idToken(for user: AuthUser, forceRefresh: Bool) async throws -> String {
            self.user = user
            refreshed = forceRefresh
            return "firebase-id-token"
        }
    }
}
