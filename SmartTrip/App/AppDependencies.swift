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

    var accommodationRepository: any AccommodationRepository?
    var accommodationSearchService: any AccommodationSearchService?

    var placeDiscoveryService: any PlaceDiscoveryService?
    var placesRepository: any PlacesRepository?
    var placeSearchService: any PlaceSearchService?

    var itineraryGenerationService: any ItineraryGenerationService?
    var itineraryDirectionsService: any ItineraryDirectionsService?
    var itineraryRepository: any ItineraryRepository?
    var budgetRepository: any BudgetRepository?
    var exchangeRateService: any ExchangeRateService?

    var placeEnrichmentRepository: any PlaceEnrichmentRepository?
    var imageLoader: ImageLoader?
    var destinationPhotos: DestinationPhotoPrefetcher?

    var lifetime: SessionLifetime = .init()

    func invalidate() {
        lifetime.invalidate()
        destinationPhotos?.invalidate()
        placeEnrichmentRepository?.invalidate()
        imageLoader?.invalidate()
        (tripRepository as? SwiftDataTripRepository)?.invalidate()
        backendHTTPClient.invalidate()
    }

    static func makeAuthCoordinator() -> AuthSessionCoordinator {
        let auth = FirebaseAuthService(presenter: {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            var controller = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
            while let presented = controller?.presentedViewController {
                controller = presented
            }
            return controller
        })
        return AuthSessionCoordinator(auth: auth, dataSession: LocalDataSession(tokenProvider: auth))
    }

    static func live(
        scope: LocalDataScope = .guest,
        factory: LocalStoreFactory? = nil,
        tokenProvider: any IDTokenProvider? = nil,
    ) throws -> AppDependencies {
        let factory = try factory ?? LocalStoreFactory.live()
        let container = try factory.open(scope)
        let weatherService = OpenMeteoWeatherService()
        let configuration = BackendConfiguration.live()
        let authorization = BackendAuthorization(scope: scope, configuration: configuration, provider: tokenProvider)
        let backendClient = BackendHTTPClient(
            configuration: configuration,
            bearerToken: { try await authorization.token(forceRefresh: false) },
            refreshBearerToken: { try await authorization.token(forceRefresh: true) },
        )
        let packingService: any PackingListGenerationService = if scope == .guest {
            SignInRequiredPackingService()
        } else {
            BackendPackingListGenerationService(client: backendClient, weatherService: weatherService)
        }
        let repository = SwiftDataTripRepository(container: container)
        let enrichment = BackendPlaceEnrichmentRepository(client: backendClient)
        let imageLoader = ImageLoader()
        let prefetch = DestinationPhotoPrefetcher(repository: enrichment, loader: imageLoader)
        repository.destinationPhotos = prefetch
        if scope != .guest {
            do { try prefetch.restore(repository.fetchTrips()) }
            catch { EnrichmentDiagnostics.event(
                "destination_prefetch",
                "restore_failed",
                detail: EnrichmentDiagnostics.failure(error),
            ) }
        }
        let placeSearch = MapKitPlaceSearchService()
        let discoveryCache = PlaceDiscoveryCache()
        let discovery = MapKitPlaceDiscoveryService(search: placeSearch, cache: discoveryCache)
        return AppDependencies(
            backendHTTPClient: backendClient,
            packingListGenerationService: packingService,
            weatherService: weatherService,
            tripRepository: repository,
            locationSearchService: MapKitLocationSearchService(),
            accommodationRepository: repository,
            accommodationSearchService: MapKitAccommodationSearchService(),
            placeDiscoveryService: discovery,
            placesRepository: repository,
            placeSearchService: placeSearch,
            itineraryGenerationService: BackendItineraryGenerationService(
                client: backendClient,
                repository: repository,
                weatherService: weatherService,
                isGuest: scope == .guest,
                placeSearchService: placeSearch,
                discovery: discovery,
                recommendationCache: discoveryCache,
            ),
            itineraryDirectionsService: MapKitItineraryDirectionsService(), itineraryRepository: repository,
            budgetRepository: repository, exchangeRateService: FrankfurterExchangeRateService(),
            placeEnrichmentRepository: enrichment,
            imageLoader: imageLoader, destinationPhotos: prefetch,
        ).scoped(to: SessionLifetime())
    }
}
