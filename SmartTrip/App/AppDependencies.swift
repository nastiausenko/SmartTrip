import Foundation
import SwiftData
import UIKit

@MainActor
struct AppDependencies {
    let backendHTTPClient: BackendHTTPClient
    #if DEBUG
    let backendHealthCheck = BackendDebugHealthCheck()
    #endif
    let packingListGenerationService: any PackingListGenerationService
    let weatherService: any WeatherService
    let tripRepository: any TripRepository
    let locationSearchService: any LocationSearchService

    var lifetime: SessionLifetime = SessionLifetime()

    func invalidate() {
        lifetime.invalidate()
        (tripRepository as? SwiftDataTripRepository)?.invalidate()
        backendHTTPClient.invalidate()
    }

    static func makeAuthCoordinator() -> AuthSessionCoordinator {
        let auth = FirebaseAuthService(presenter: {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            var controller = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
            while let presented = controller?.presentedViewController { controller = presented }
            return controller
        })
        return AuthSessionCoordinator(auth: auth, dataSession: LocalDataSession(tokenProvider: auth))
    }

    static func live(scope: LocalDataScope = .guest, factory: LocalStoreFactory? = nil, tokenProvider: (any IDTokenProvider)? = nil) throws -> AppDependencies {
        let factory = try factory ?? LocalStoreFactory.live()
        let container = try factory.open(scope)
        let weatherService = OpenMeteoWeatherService()
        let configuration = BackendConfiguration.live()
        let backendClient = BackendHTTPClient(configuration: configuration, bearerToken: {
            #if DEBUG
            if let url = configuration.baseURL.flatMap(URL.init(string:)),
               url.host == "127.0.0.1", let token = ProcessInfo.processInfo.environment["SMARTTRIP_BACKEND_BEARER_TOKEN"],
               !token.isEmpty { return token }
            #endif
            guard configuration.baseURL.flatMap(URL.init(string:))?.scheme == "https",
                  case let .account(projectID, uid) = scope, let tokenProvider else { return nil }
            return try await tokenProvider.idToken(for: AuthUser(projectID: projectID, uid: uid, displayName: nil), forceRefresh: false)
        })
        return AppDependencies(
            backendHTTPClient: backendClient,
            packingListGenerationService: BackendPackingListGenerationService(client: backendClient, weatherService: weatherService),
            weatherService: weatherService,
            tripRepository: SwiftDataTripRepository(container: container),
            locationSearchService: MapKitLocationSearchService()
        ).scoped(to: SessionLifetime())
    }
}
