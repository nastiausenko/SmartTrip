import Foundation

@MainActor
struct BackendAuthorization {
    let scope: LocalDataScope
    let configuration: BackendConfiguration
    let provider: any IDTokenProvider?
    var environment: [String: String] = ProcessInfo.processInfo.environment

    func token(forceRefresh: Bool) async throws -> String? {
        guard case let .account(projectID, uid) = scope else {
            return nil
        }
        let mode = environment["SMARTTRIP_BACKEND_AUTH_MODE"] ?? "Firebase"
        #if DEBUG
            if mode == "LocalDevelopment" {
                guard let url = configuration.baseURL.flatMap(URL.init(string:)), url.host == "127.0.0.1",
                      url.scheme == "http" || url.scheme == "https"
                else {
                    throw BackendHTTPError.invalidConfiguration
                }
                return environment["SMARTTRIP_BACKEND_BEARER_TOKEN"]
            }
        #endif
        guard mode == "Firebase", configuration.baseURL.flatMap(URL.init(string:))?.scheme == "https" else {
            throw BackendHTTPError.invalidConfiguration
        }
        guard let provider else {
            return nil
        }
        return try await provider.idToken(
            for: AuthUser(projectID: projectID, uid: uid, displayName: nil),
            forceRefresh: forceRefresh,
        )
    }
}

struct SignInRequiredPackingService: PackingListGenerationService {
    func generate(
        for _: TripPlan,
        scope _: PackingListScope,
        plannedActivities _: [UUID: [String]],
        language _: String,
        activities _: [PackingActivity],
        calendar _: Calendar,
    ) async throws -> Checklist {
        throw PackingListGenerationError.accessDenied
    }
}
