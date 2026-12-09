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

    var accommodationRepository: (any AccommodationRepository)? = nil
    var accommodationSearchService: (any AccommodationSearchService)? = nil
    
    var placeDiscoveryService: (any PlaceDiscoveryService)? = nil
    var placesRepository: (any PlacesRepository)? = nil
    var placeSearchService: (any PlaceSearchService)? = nil

    var itineraryGenerationService: (any ItineraryGenerationService)? = nil
    var itineraryDirectionsService: (any ItineraryDirectionsService)? = nil
    var itineraryRepository: (any ItineraryRepository)? = nil
    var budgetRepository: (any BudgetRepository)? = nil
    var exchangeRateService: (any ExchangeRateService)? = nil

    var placeEnrichmentRepository: (any PlaceEnrichmentRepository)? = nil
    var imageLoader: ImageLoader? = nil
    var destinationPhotos: DestinationPhotoPrefetcher? = nil

    var lifetime: SessionLifetime = SessionLifetime()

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
        let authorization = BackendAuthorization(scope: scope, configuration: configuration, provider: tokenProvider)
        let backendClient = BackendHTTPClient(configuration: configuration,
            bearerToken: { try await authorization.token(forceRefresh: false) },
            refreshBearerToken: { try await authorization.token(forceRefresh: true) })
        let packingService: any PackingListGenerationService
        if scope == .guest { packingService = SignInRequiredPackingService() }
        else { packingService = BackendPackingListGenerationService(client: backendClient, weatherService: weatherService) }
        let repository = SwiftDataTripRepository(container: container)
        let enrichment = BackendPlaceEnrichmentRepository(client: backendClient)
        let imageLoader = ImageLoader()
        let prefetch = DestinationPhotoPrefetcher(repository: enrichment, loader: imageLoader)
        repository.destinationPhotos = prefetch
        if scope != .guest {
            do { prefetch.restore(try repository.fetchTrips()) }
            catch { EnrichmentDiagnostics.event("destination_prefetch", "restore_failed", detail: EnrichmentDiagnostics.failure(error)) }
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
            itineraryGenerationService: BackendItineraryGenerationService(client: backendClient, repository: repository, weatherService: weatherService, isGuest: scope == .guest, placeSearchService: placeSearch, discovery: discovery, recommendationCache: discoveryCache),
            itineraryDirectionsService: MapKitItineraryDirectionsService(), itineraryRepository: repository, budgetRepository: repository, exchangeRateService: FrankfurterExchangeRateService(),
            placeEnrichmentRepository: enrichment,
            imageLoader: imageLoader, destinationPhotos: prefetch
        ).scoped(to: SessionLifetime())
    }
}
