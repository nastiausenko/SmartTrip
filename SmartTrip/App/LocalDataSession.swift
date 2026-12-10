import Foundation
import Observation

@MainActor
final class SessionLifetime {
    private var cancellations: [UUID: () -> Void] = [:]
    private(set) var isActive = true

    func run<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        guard isActive else {
            throw CancellationError()
        }
        let id = UUID()
        let task = Task { try await operation() }
        cancellations[id] = { task.cancel() }
        defer { cancellations[id] = nil }
        let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        guard isActive, !Task.isCancelled else {
            throw CancellationError()
        }
        return value
    }

    func invalidate() {
        isActive = false
        let callbacks = cancellations.values
        cancellations.removeAll()
        for cancel in callbacks {
            cancel()
        }
    }
}

@MainActor
@Observable
final class LocalDataSession {
    private(set) var dependencies: AppDependencies?
    private(set) var error: String?
    private(set) var identity = UUID()
    private(set) var scope: LocalDataScope = .guest
    private var factory: LocalStoreFactory?
    private let tokenProvider: any IDTokenProvider?

    init(factory: LocalStoreFactory? = nil, tokenProvider: any IDTokenProvider? = nil) {
        self.factory = factory
        self.tokenProvider = tokenProvider
    }

    func close() {
        dependencies?.invalidate()
        dependencies = nil
        identity = UUID()
    }

    /// Call only after the caller has resolved unsaved drafts; switching discards the old UI tree.
    func switchStore(to scope: LocalDataScope) {
        close()
        error = nil
        self.scope = scope
        do {
            let factory = try factory ?? LocalStoreFactory.live()
            self.factory = factory
            dependencies = try AppDependencies.live(scope: scope, factory: factory, tokenProvider: tokenProvider)
        } catch { self.error = L10n.error(error) }
    }

    func retry() { switchStore(to: scope) }
}

private struct SessionPackingService: PackingListGenerationService {
    let base: any PackingListGenerationService
    let lifetime: SessionLifetime
    func generate(
        for trip: TripPlan,
        scope: PackingListScope,
        plannedActivities: [UUID: [String]],
        language: String,
        activities: [PackingActivity],
        calendar: Calendar,
    ) async throws -> Checklist {
        try await lifetime.run { try await base.generate(
            for: trip,
            scope: scope,
            plannedActivities: plannedActivities,
            language: language,
            activities: activities,
            calendar: calendar,
        ) }
    }
}

private struct SessionWeatherService: WeatherService {
    let base: any WeatherService
    let lifetime: SessionLifetime
    func weather(for destination: DestinationPlan, calendar: Calendar) async throws -> StayWeather {
        try await lifetime.run { try await base.weather(for: destination, calendar: calendar) }
    }
}

private struct SessionLocationService: LocationSearchService {
    let base: any LocationSearchService
    let lifetime: SessionLifetime
    func search(query: String) async throws -> [LocationCandidate] {
        try await lifetime.run { try await base.search(query: query) }
    }

    func resolve(_ candidate: LocationCandidate) async throws -> LocationCandidate {
        try await lifetime.run { try await base.resolve(candidate) }
    }
}

private struct SessionAccommodationSearchService: AccommodationSearchService {
    let base: any AccommodationSearchService
    let lifetime: SessionLifetime
    func search(query: String, near coordinate: GeographicCoordinate) async throws -> [LocationCandidate] {
        try await lifetime.run { try await base.search(query: query, near: coordinate) }
    }
}

private struct SessionPlaceSearchService: PlaceSearchService {
    let base: any PlaceSearchService
    let lifetime: SessionLifetime
    func search(_ query: PlaceSearchQuery) async throws -> [PlaceCandidate] {
        try await lifetime.run { try await base.search(query) }
    }
}

private struct SessionItineraryGenerationService: ItineraryGenerationService {
    let base: any ItineraryGenerationService
    let lifetime: SessionLifetime
    func generate(
        tripID: UUID,
        destinationID: UUID,
        timeZoneID: String,
        settings: ItineraryGenerationSettings,
    ) async throws -> ItineraryProposal {
        try await lifetime.run { try await base.generate(
            tripID: tripID,
            destinationID: destinationID,
            timeZoneID: timeZoneID,
            settings: settings,
        ) }
    }
}

private struct SessionPlaceDiscoveryService: PlaceDiscoveryService {
    let base: any PlaceDiscoveryService
    let lifetime: SessionLifetime
    func resolve(
        _ suggestions: [PlaceDiscoverySuggestion],
        center: GeographicCoordinate,
        radiusMeters: Double,
        limit: Int,
        excluding: [PlaceCandidate],
    ) async throws -> [PlaceCandidate] {
        try await lifetime.run { try await base.resolve(
            suggestions,
            center: center,
            radiusMeters: radiusMeters,
            limit: limit,
            excluding: excluding,
        ) }
    }
}

extension AppDependencies {
    func scoped(to lifetime: SessionLifetime) -> AppDependencies {
        AppDependencies(
            backendHTTPClient: backendHTTPClient,
            packingListGenerationService: SessionPackingService(
                base: packingListGenerationService,
                lifetime: lifetime,
            ),
            weatherService: SessionWeatherService(base: weatherService, lifetime: lifetime),
            tripRepository: tripRepository,
            locationSearchService: SessionLocationService(base: locationSearchService, lifetime: lifetime),
            accommodationRepository: accommodationRepository,
            accommodationSearchService: accommodationSearchService.map { SessionAccommodationSearchService(
                base: $0,
                lifetime: lifetime,
            ) },
            placeDiscoveryService: placeDiscoveryService.map { SessionPlaceDiscoveryService(
                base: $0,
                lifetime: lifetime,
            ) },
            placesRepository: placesRepository,
            placeSearchService: placeSearchService.map { SessionPlaceSearchService(
                base: $0,
                lifetime: lifetime,
            ) },
            itineraryGenerationService: itineraryGenerationService.map { SessionItineraryGenerationService(
                base: $0,
                lifetime: lifetime,
            ) },
            itineraryDirectionsService: itineraryDirectionsService,
            itineraryRepository: itineraryRepository,
            budgetRepository: budgetRepository,
            exchangeRateService: exchangeRateService,
            placeEnrichmentRepository: placeEnrichmentRepository,
            imageLoader: imageLoader,
            destinationPhotos: destinationPhotos,
            lifetime: lifetime,
        )
    }
}
