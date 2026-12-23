import CryptoKit
import Foundation
import OSLog

@MainActor final class BackendItineraryGenerationService: ItineraryGenerationService {
    private let directions: any ItineraryDirectionsService
    private let placeSearch: any PlaceSearchService?
    private let client: BackendHTTPClient
    private let repository: any ItineraryRepository
    private let weatherService: any WeatherService
    private let discovery: any PlaceDiscoveryService?
    private let recommendationCache: PlaceDiscoveryCache
    private let isGuest: Bool
    init(
        client: BackendHTTPClient,
        repository: any ItineraryRepository,
        weatherService: any WeatherService,
        isGuest: Bool = false,
        placeSearchService: any PlaceSearchService? = nil,
        discovery: any PlaceDiscoveryService? = nil,
        recommendationCache: PlaceDiscoveryCache? = nil,
        directions: any ItineraryDirectionsService? = nil,
    ) {
        self.directions = directions ?? MapKitItineraryDirectionsService(); placeSearch = placeSearchService
        self.client = client; self.repository = repository; self.weatherService = weatherService; self.isGuest = isGuest
        let cache = recommendationCache ?? PlaceDiscoveryCache()
        self.recommendationCache = cache
        self.discovery = discovery ?? placeSearchService.map { MapKitPlaceDiscoveryService(search: $0, cache: cache) }
    }

    func generate(
        tripID: UUID,
        destinationID: UUID,
        timeZoneID: String,
        settings: ItineraryGenerationSettings,
    ) async throws -> ItineraryProposal {
        try Task.checkCancellation()
        guard !isGuest else {
            throw ItineraryGenerationError.accessDenied
        }
        let input = try repository.itineraryGenerationInput(
            tripID: tripID,
            destinationID: destinationID,
            timeZoneID: timeZoneID,
        )
        var context = try ItineraryContextBuilder().prepare(input, settings: settings)
        if settings.options.weatherConditions {
            var calendar = Calendar(identifier: .gregorian); calendar
                .timeZone = TimeZone(identifier: timeZoneID) ?? .current
            do {
                let weather = try await weatherService.weather(for: input.destination, calendar: calendar)
                // Weather dates are destination-local day keys; equivalent IANA aliases need not match.
                context.request.weather = weather.days.filter { context.targetDates.contains($0.date) }
                    .compactMap { day in
                        let min = day.values[.minimumTemperature]?.value, max = day.values[.maximumTemperature]?.value
                        let condition = day.values[.condition]?.value
                        let probability = day.values[.precipitationProbability]?.value
                        let rain = day.historicalRainFrequency
                        guard [min, max].compactMap(\.self).allSatisfy({ $0.isFinite && (-100 ... 70).contains($0) }),
                              !(min != nil && max != nil && (min ?? 0) > (max ?? 0)),
                              probability.map({ $0.isFinite && (0 ... 100).contains($0) }) ?? true,
                              rain.map({ $0.isFinite && (0 ... 1).contains($0) }) ?? true,
                              condition.map({ $0.isFinite && (0 ... 99).contains($0) && $0.rounded() == $0 }) ?? true
                        else {
                            return nil
                        }
                        return .init(
                            date: day.date,
                            source: day.source.rawValue,
                            isComplete: ItineraryPlanQuality.weatherComplete(day),
                            minTemperatureCelsius: min,
                            maxTemperatureCelsius: max,
                            conditionCode: condition.map(Int.init),
                            precipitationProbabilityPercent: day.source == .forecast ? probability : nil,
                            historicalRainFrequency: day.source == .forecast ? nil : rain,
                        )
                    }
            } catch is CancellationError { throw CancellationError() }
            catch { context.request.weather = nil }
        }
        ItineraryPlanQuality.log
            .info(
                "Weather: requestedDays=\(context.targetDates.count), receivedDays=\(context.request.weather?.count ?? 0), completeDays=\(context.request.weather?.filter(\.isComplete).count ?? 0)",
            )
        var recommendations: [ItineraryItem] = []
        var recommendationsUnavailable = false
        if settings.placeSelection != .myPlaces, ItineraryRecommendationVerification.budget(context: context) > 0 {
            do {
                recommendations = try await recommendedPlaces(context: context)
                recommendationsUnavailable = recommendations.isEmpty
            } catch is CancellationError { throw CancellationError() }
            catch let error as BackendHTTPError {
                if case let .http(status, _, _) = error, [401, 403, 429].contains(status) {
                    throw error
                }
                recommendationsUnavailable = true
            } catch { recommendationsUnavailable = true }
            if recommendationsUnavailable,
               settings.placeSelection == .recommendedPlaces || context.request.places.isEmpty && context.activities
                   .isEmpty
            {
                throw ItineraryGenerationError.recommendationsUnavailable
            }
            let weather = context.request.weather
            context = try ItineraryContextBuilder().prepare(input, settings: settings, recommendations: recommendations)
            context.request.weather = weather
        }
        try Task.checkCancellation()
        let body = try JSONEncoder().encode(context.request)
        guard body.count <= 32768 else {
            ItineraryPlanQuality.log.error("Context exceeds request limit: bytes=\(body.count)")
            throw ItineraryGenerationError.invalidContext
        }
        let data = try await client.data(path: "/api/v1/ai/itinerary", method: .post, body: body)
        try Task.checkCancellation()
        let current = try repository.itineraryGenerationInput(
            tripID: tripID,
            destinationID: destinationID,
            timeZoneID: timeZoneID,
        )
        guard try ItineraryContextBuilder().prepare(current, settings: settings, recommendations: recommendations)
            .fingerprint == context.fingerprint
        else {
            throw ItineraryGenerationError.staleProposal
        }
        _ = try ItineraryProposalValidator().proposal(data: data, context: context)
        let checked = try await ItineraryPlanQuality().evaluate(data: data, context: context, directions: directions)
        let proposal = try ItineraryProposalValidator().proposal(data: checked, context: context)
        if recommendationsUnavailable {
            return ItineraryProposal(
                input: proposal.input,
                settings: proposal.settings,
                fingerprint: proposal.fingerprint,
                days: proposal.days,
                changes: proposal.changes,
                warningCodes: proposal.warningCodes + ["recommendationsUnavailable"],
                responseData: proposal.responseData,
                recommendedPlaces: proposal.recommendedPlaces,
            )
        }
        return proposal
    }

    private func recommendedPlaces(context: PreparedItineraryContext) async throws -> [ItineraryItem] {
        guard let discovery, let center = context.input.destination.coordinate,
              center.isValid
        else {
            throw ItineraryGenerationError.recommendationsUnavailable
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(context.request)
        guard data.count <= 32768 else {
            ItineraryPlanQuality.log.error("Recommendation context exceeds request limit: bytes=\(data.count)")
            throw ItineraryGenerationError.invalidContext
        }
        let key = "verified:" + SHA256.hash(data: data + Data(context.fingerprint.utf8))
            .map { String(format: "%02x", $0) }.joined()
        if let cached = recommendationCache.candidates(for: key) {
            return cached.map(Self.snapshot)
        }
        let response = try await client.data(path: "/api/v1/ai/itinerary/recommendations", method: .post, body: data)
        let suggestions = try ItineraryRecommendationNames.decode(response)
        let own = context.input.places.map { ItineraryItem(
            savedPlaceID: $0.id,
            title: $0.name,
            placeCoordinate: $0.coordinate,
            placeCategory: $0.category,
            providerPlaceID: $0.providerPlaceID,
        ) } + context.input.days.flatMap(\.items)
        let excluded = own.compactMap { item -> PlaceCandidate? in
            guard let coordinate = item.placeCoordinate else {
                return nil
            }
            return PlaceCandidate(
                id: item.id,
                name: item.title,
                address: nil,
                coordinate: coordinate,
                category: item.placeCategory ?? .other,
                providerPlaceID: item.providerPlaceID,
            )
        }
        let verified = try await discovery.resolve(
            suggestions.places,
            center: center,
            radiusMeters: 30000,
            limit: ItineraryRecommendationVerification.budget(context: context),
            excluding: excluded,
        )
        var candidates = verified
            .filter { candidate in
                !own
                    .contains {
                        $0.placeCoordinate == nil && PlaceDiscoveryResolver
                            .normalized($0.title) == PlaceDiscoveryResolver
                            .normalized(candidate.name)
                    }
            }
        let target = ItineraryRecommendationVerification.budget(context: context)
        if candidates.count < target, let placeSearch {
            let extra: [PlaceCandidate]
            do { extra = try await placeSearch.search(.init(center: center, radiusMeters: 30000)) }
            catch is CancellationError { throw CancellationError() }
            catch { extra = []; ItineraryPlanQuality.log.notice("Supplementary discovery unavailable") }
            for candidate in extra where candidates.count < target {
                if !(excluded + candidates)
                    .contains(where: { PlaceDiscoveryResolver.samePlace($0, candidate) })
                {
                    candidates.append(candidate)
                }
            }
        }
        ItineraryPlanQuality.log
            .info(
                "Discovery: suggested=\(suggestions.places.count), verified=\(verified.count), final=\(candidates.count), target=\(target)",
            )
        try Task.checkCancellation()
        if !candidates.isEmpty {
            recommendationCache.store(candidates, for: key)
        }
        return candidates.map(Self.snapshot)
    }

    private static func snapshot(_ candidate: PlaceCandidate) -> ItineraryItem {
        ItineraryItem(
            title: candidate.name,
            placeCoordinate: candidate.coordinate,
            placeCategory: candidate.category,
            providerPlaceID: candidate.providerPlaceID,
            isAISuggested: true,
        )
    }
}
