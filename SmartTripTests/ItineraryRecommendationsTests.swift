@testable import SmartTrip
import SwiftData
import XCTest

@MainActor final class ItineraryRecommendationsTests: XCTestCase {
    private func fixture(own: Bool = true) throws -> (SwiftDataTripRepository, TripPlan) {
        let repo = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-10T12:00:00Z"))
        let destination = DestinationPlan(
            name: "Paris",
            arrivalDate: date,
            departureDate: date,
            coordinate: GeographicCoordinate(latitude: 48, longitude: 2),
        )
        let trip = TripPlan(name: "Trip", destinations: [destination]); try repo.save(trip)
        if own {
            try repo.savePlace(
                SavedPlace(destinationID: destination.id, name: "Own museum", coordinate: GeographicCoordinate(
                    latitude: 48,
                    longitude: 2,
                ), category: .museum, priority: .mustVisit),
                tripID: trip.id,
            )
        }
        return (repo, trip)
    }

    private func settings(_ mode: ItineraryPlaceSelection) -> ItineraryGenerationSettings { .init(
        scope: .selectedDay,
        selectedDate: "2026-12-10",
        language: "uk",
        options: .init(weatherConditions: false),
        placeSelection: mode,
    ) }
    private func client() -> BackendHTTPClient {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [RecommendationHTTP.self]
        RecommendationHTTP.recCalls = 0; RecommendationHTTP.planCalls = 0
        return BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "https://example.com"),
            session: URLSession(configuration: config),
            bearerToken: { "stub" },
        )
    }

    func testRecommendedModeWithoutSavedPlacesVerifiesCachesAndAppliesOnlySnapshots() async throws {
        let (repo, trip) = try fixture(own: false)
        let client = client(); defer { client.invalidate() }
        let search = RecommendationSearch()
        let service = BackendItineraryGenerationService(
            client: client,
            repository: repo,
            weatherService: RecommendationWeather(),
            placeSearchService: search,
            directions: QualityStubDirections(),
        )
        let id = try XCTUnwrap(trip.destinations.first?.id)
        let proposal = try await service.generate(
            tripID: trip.id,
            destinationID: id,
            timeZoneID: "UTC",
            settings: settings(.recommendedPlaces),
        )
        XCTAssertEqual(proposal.days.first?.items.first?.title, "New Museum")
        XCTAssertEqual(proposal.days.first?.items.first?.isAISuggested, true)
        XCTAssertNil(proposal.days.first?.items.first?.savedPlaceID)
        _ = try await service.generate(
            tripID: trip.id,
            destinationID: id,
            timeZoneID: "UTC",
            settings: settings(.recommendedPlaces),
        )
        XCTAssertEqual(RecommendationHTTP.recCalls, 1); XCTAssertEqual(RecommendationHTTP.planCalls, 2); XCTAssertEqual(
            search.calls,
            2,
        )
        try repo.applyItineraryProposal(proposal)
        XCTAssertTrue(try repo.fetchPlaces(tripID: trip.id, destinationID: id).isEmpty)
        XCTAssertEqual(
            try repo.itineraryDays(tripID: trip.id, destinationID: id).first?.items.first?.isAISuggested,
            true,
        )
    }

    func testMyPlacesSkipsRecommendationsAndCombinedKeepsPersonalPriority() async throws {
        let (repo, trip) = try fixture()
        let client = client(); defer { client.invalidate() }
        let search = RecommendationSearch()
        let service = BackendItineraryGenerationService(
            client: client,
            repository: repo,
            weatherService: RecommendationWeather(),
            placeSearchService: search,
            directions: QualityStubDirections(),
        )
        let id = try XCTUnwrap(trip.destinations.first?.id)
        _ = try await service.generate(
            tripID: trip.id,
            destinationID: id,
            timeZoneID: "UTC",
            settings: settings(.myPlaces),
        )
        XCTAssertEqual(RecommendationHTTP.recCalls, 0); XCTAssertEqual(search.calls, 0)
        let proposal = try await service.generate(
            tripID: trip.id,
            destinationID: id,
            timeZoneID: "UTC",
            settings: settings(.combined),
        )
        XCTAssertEqual(proposal.recommendedPlaces.count, 1)
        let places = try XCTUnwrap(RecommendationHTTP.lastPlan?["places"] as? [[String: Any]])
        XCTAssertEqual(places.first { $0["name"] as? String == "Own museum" }?["priority"] as? String, "mustVisit")
        XCTAssertEqual(places.first { $0["name"] as? String == "New Museum" }?["isRecommendation"] as? Bool, true)
    }

    func testVerificationRejectsWrongRegionCategoryNameAndDuplicates() {
        let center = GeographicCoordinate(latitude: 48, longitude: 2)
        let suggestion = ItineraryRecommendationName(name: "New Museum", category: .museum)
        func candidate(
            _ name: String = "New Museum",
            category: PlaceCategory = .museum,
            latitude: Double = 48,
        ) -> PlaceCandidate { .init(
            id: UUID(),
            name: name,
            address: nil,
            coordinate: .init(latitude: latitude, longitude: 2),
            category: category,
            providerPlaceID: "museum",
        ) }
        for invalid in [candidate("Wrong Museum"), candidate(category: .food), candidate(latitude: 55)] {
            XCTAssertNil(ItineraryRecommendationVerification.match(
                suggestion,
                candidates: [invalid],
                center: center,
                excluded: [],
            ))
        }
        let valid = ItineraryRecommendationVerification.match(
            suggestion,
            candidates: [candidate()],
            center: center,
            excluded: [],
        )
        XCTAssertNotNil(valid)
        XCTAssertNil(ItineraryRecommendationVerification.match(
            suggestion,
            candidates: [candidate()],
            center: center,
            excluded: [ItineraryItem(title: "New Museum")],
        ))
        XCTAssertNil(ItineraryRecommendationVerification.match(
            suggestion,
            candidates: [candidate()],
            center: center,
            excluded: [valid].compactMap(\.self),
        ))
    }

    func testDefaultsAndFullDayRecommendationBudget() throws {
        let (repo, trip) = try fixture(own: false)
        let id = try XCTUnwrap(trip.destinations.first?.id)
        let vm = ItineraryOptimizationViewModel(
            tripID: trip.id,
            destinationID: id,
            timeZoneID: "UTC",
            selectedDate: "2026-12-10",
            scope: .selectedDay,
            service: nil,
            repository: repo,
        )
        XCTAssertEqual(vm.placeSelection, .recommendedPlaces)
        let day = ItineraryDay(
            destinationID: id,
            date: "2026-12-10",
            timeZoneID: "UTC",
            items: [ItineraryItem(title: "Full day", durationMinutes: 600)],
        )
        try repo.saveItineraryDay(day, tripID: trip.id)
        let input = try repo.itineraryGenerationInput(tripID: trip.id, destinationID: id, timeZoneID: "UTC")
        let prepared = try ItineraryContextBuilder().prepare(input, settings: settings(.combined))
        XCTAssertEqual(ItineraryRecommendationVerification.budget(context: prepared), 0)
        let withActivities = ItineraryOptimizationViewModel(
            tripID: trip.id,
            destinationID: id,
            timeZoneID: "UTC",
            selectedDate: "2026-12-10",
            scope: .entireStay,
            service: nil,
            repository: repo,
        )
        XCTAssertEqual(withActivities.placeSelection, .combined)
        withActivities.options.keepExistingActivities = false
        XCTAssertEqual(withActivities.placeSelection, .combined)
    }
}

@MainActor private final class RecommendationSearch: PlaceSearchService {
    var calls = 0
    func search(_: PlaceSearchQuery) async throws -> [PlaceCandidate] {
        calls += 1
        return [.init(
            id: UUID(),
            name: "New Museum",
            address: nil,
            coordinate: .init(latitude: 48.01, longitude: 2),
            category: .museum,
            providerPlaceID: "newMuseum",
        )]
    }
}

@MainActor private struct RecommendationWeather: WeatherService {
    func weather(
        for _: DestinationPlan,
        calendar _: Calendar,
    ) async throws -> StayWeather { throw WeatherError.missingLocationOrDates }
}

private final class RecommendationHTTP: URLProtocol {
    nonisolated(unsafe) static var recCalls = 0
    nonisolated(unsafe) static var planCalls = 0
    nonisolated(unsafe) static var lastPlan: [String: Any]?
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let body: Data
            if request.url?.path.hasSuffix("recommendations") == true {
                Self.recCalls += 1; body = Data(#"{"places":[{"name":"New Museum","category":"museum"}]}"#.utf8)
            } else {
                Self.planCalls += 1
                var requestData = request.httpBody ?? Data()
                if let stream = request.httpBodyStream {
                    stream.open(); defer { stream.close() }; var buffer = [UInt8](
                        repeating: 0,
                        count: 1024,
                    ); while true {
                        let n = stream.read(&buffer, maxLength: 1024); if n <= 0 {
                            break
                        }; requestData
                            .append(contentsOf: buffer.prefix(n))
                    }
                }
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: requestData) as? [String: Any]); Self
                    .lastPlan = json
                let places = try XCTUnwrap(json["places"] as? [[String: Any]])
                let place = places.first { $0["isRecommendation"] as? Bool == true } ?? places.first
                var activities: [[String: Any]] = []
                if let ref = place?["ref"] as? String {
                    activities = [[
                        "activityRef": NSNull(),
                        "placeRef": ref,
                        "order": 0,
                        "recommendedStartMinute": 600,
                        "recommendedDurationMinutes": 60,
                    ]]
                }
                body = try JSONSerialization.data(withJSONObject: [
                    "days": [["date": "2026-12-10", "activities": activities]],
                    "omittedActivityRefs": [],
                    "warnings": [],
                ])
            }
            guard let url = request.url, let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"],
            ) else {
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed); client?.urlProtocol(
                self,
                didLoad: body,
            ); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    override func stopLoading() {}
}
