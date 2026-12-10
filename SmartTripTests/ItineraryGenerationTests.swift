@testable import SmartTrip
import SwiftData
import XCTest

@MainActor final class ItineraryGenerationTests: XCTestCase {
    private func fixture() throws -> (SwiftDataTripRepository, TripPlan, SavedPlace) {
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        let formatter = ISO8601DateFormatter()
        let first = try XCTUnwrap(formatter.date(from: "2026-12-10T12:00:00Z"))
        let last = try XCTUnwrap(formatter.date(from: "2026-12-11T12:00:00Z"))
        let destination = DestinationPlan(name: "Paris", country: "France", arrivalDate: first, departureDate: last)
        let trip = TripPlan(name: "Trip", destinations: [destination])
        try repository.save(trip)
        let place = SavedPlace(
            destinationID: destination.id,
            name: "Museum",
            coordinate: GeographicCoordinate(latitude: 48, longitude: 2),
            category: .museum,
            priority: .mustVisit,
        )
        try repository.savePlace(place, tripID: trip.id)
        return (repository, trip, place)
    }

    private func settings(
        _ scope: ItineraryGenerationScope = .selectedDay,
        keep: Bool = true,
    ) -> ItineraryGenerationSettings {
        .init(
            scope: scope,
            selectedDate: scope == .selectedDay ? "2026-12-10" : nil,
            language: "uk",
            options: .init(keepExistingActivities: keep),
        )
    }

    private func prepare(
        _ repository: SwiftDataTripRepository,
        _ trip: TripPlan,
        _ settings: ItineraryGenerationSettings? = nil,
    ) throws -> PreparedItineraryContext {
        try ItineraryContextBuilder().prepare(
            repository
                .itineraryGenerationInput(
                    tripID: trip.id,
                    destinationID: XCTUnwrap(trip.destinations.first).id,
                    timeZoneID: "UTC",
                ),
            settings: settings ?? self.settings(),
        )
    }

    private func data(_ json: String) -> Data { Data(json.utf8) }
    private let newVisit = #"{"days":[{"date":"2026-12-10","activities":[{"activityRef":null,"placeRef":"p1","order":0,"recommendedStartMinute":600,"recommendedDurationMinutes":60}]}],"omittedActivityRefs":[],"warnings":[]}"#
    func testContextUsesTemporaryRefsAndFingerprintDetectsNotesPrioritiesAndDates() throws {
        let (repo, trip, place) = try fixture()
        let first = try prepare(repo, trip)
        let body = try JSONEncoder().encode(first.request)
        let text = try XCTUnwrap(String(data: body, encoding: .utf8))
        XCTAssertFalse(text.contains(trip.id.uuidString)); XCTAssertFalse(text.contains(place.id.uuidString))
        XCTAssertEqual(first.request.places.first?.priority, "mustVisit")
        let day = ItineraryDay(
            destinationID: place.destinationID,
            date: "2026-12-10",
            timeZoneID: "UTC",
            notes: "Notes",
        )
        try repo.saveItineraryDay(day, tripID: trip.id)
        XCTAssertNotEqual(try prepare(repo, trip).fingerprint, first.fingerprint)
        let afterNotes = try prepare(repo, trip)
        var updated = place; updated.priority = .optional
        try repo.savePlace(updated, tripID: trip.id)
        XCTAssertNotEqual(try prepare(repo, trip).fingerprint, afterNotes.fingerprint)
        let entire = try prepare(repo, trip, settings(.entireStay))
        let json = try XCTUnwrap(
            JSONSerialization
                .jsonObject(with: JSONEncoder().encode(entire.request)) as? [String: Any],
        )
        XCTAssertTrue(json["selectedDate"] is NSNull)
    }

    func testNewProposalIsTransientAndApplyPreservesNotesAndOtherDays() throws {
        let (repo, trip, place) = try fixture()
        let notes = ItineraryDay(
            destinationID: place.destinationID,
            date: "2026-12-10",
            timeZoneID: "UTC",
            notes: "Keep",
        )
        let other = ItineraryDay(
            destinationID: place.destinationID,
            date: "2026-12-11",
            timeZoneID: "UTC",
            notes: "Other",
            items: [ItineraryItem(title: "Custom")],
        )
        try repo.saveItineraryDay(notes, tripID: trip.id); try repo.saveItineraryDay(other, tripID: trip.id)
        let context = try prepare(repo, trip)
        let proposal = try ItineraryProposalValidator().proposal(data: data(newVisit), context: context)
        XCTAssertEqual(proposal.changes.first?.kind, .added)
        XCTAssertEqual(
            try repo.itineraryDays(tripID: trip.id, destinationID: place.destinationID).first?.items.count,
            0,
        )
        try repo.applyItineraryProposal(proposal)
        let saved = try repo.itineraryDays(tripID: trip.id, destinationID: place.destinationID)
        XCTAssertEqual(saved.first?.notes, "Keep"); XCTAssertEqual(saved.last, other)
        XCTAssertEqual(saved.first?.items.first?.id, proposal.days.first?.items.first?.id)
        XCTAssertThrowsError(try repo.applyItineraryProposal(proposal))
    }

    func testValidationRejectsRefsScopeTimesExtraFieldsAndPreservesExisting() throws {
        let (repo, trip, place) = try fixture()
        let context = try prepare(repo, trip)
        for invalid in [
            newVisit.replacingOccurrences(of: "p1", with: "missing"),
            newVisit.replacingOccurrences(of: "2026-12-10", with: "2026-12-11"),
            newVisit.replacingOccurrences(of: "600", with: "1440"),
            newVisit.replacingOccurrences(of: #""order":0"#, with: #""order":0,"coordinate":{}"#),
            newVisit.replacingOccurrences(of: #""activityRef":null,"#, with: ""),
        ] {
            XCTAssertThrowsError(try ItineraryProposalValidator().proposal(data: data(invalid), context: context))
        }
        let day = ItineraryDay(
            destinationID: place.destinationID,
            date: "2026-12-11",
            timeZoneID: "UTC",
            items: [ItineraryItem(savedPlaceID: place.id, title: place.name)],
        )
        try repo.saveItineraryDay(day, tripID: trip.id)
        XCTAssertThrowsError(try ItineraryProposalValidator().proposal(
            data: data(newVisit),
            context: prepare(repo, trip),
        ))
    }

    func testEntireStayMovesAtomicallyAndRejectsTamperingOrForeignSession() throws {
        let (repo, trip, place) = try fixture()
        let day = ItineraryDay(
            destinationID: place.destinationID,
            date: "2026-12-10",
            timeZoneID: "UTC",
            notes: "Original",
            items: [ItineraryItem(savedPlaceID: place.id, title: place.name, startMinute: 600, durationMinutes: 60)],
        )
        try repo.saveItineraryDay(day, tripID: trip.id)
        let context = try prepare(repo, trip, settings(.entireStay))
        let result = #"{"days":[{"date":"2026-12-10","activities":[]},{"date":"2026-12-11","activities":[{"activityRef":"a1","placeRef":"p1","order":0,"recommendedStartMinute":600,"recommendedDurationMinutes":60}]}],"omittedActivityRefs":[],"warnings":[]}"#
        let proposal = try ItineraryProposalValidator().proposal(data: data(result), context: context)
        XCTAssertTrue(proposal.changes.contains { $0.kind == .moved })
        let foreign = SwiftDataTripRepository(container: repo.container)
        XCTAssertThrowsError(try foreign.applyItineraryProposal(proposal))
        let tampered = ItineraryProposal(
            input: proposal.input,
            settings: proposal.settings,
            fingerprint: proposal.fingerprint,
            days: proposal.days,
            changes: [],
            warningCodes: [],
            responseData: data(result.replacingOccurrences(of: "p1", with: "wrong")),
        )
        XCTAssertThrowsError(try repo.applyItineraryProposal(tampered))
        XCTAssertEqual(try repo.itineraryDays(tripID: trip.id, destinationID: place.destinationID), [day])
        try repo.applyItineraryProposal(proposal)
        let saved = try repo.itineraryDays(tripID: trip.id, destinationID: place.destinationID)
        XCTAssertEqual(saved.first?.notes, "Original"); XCTAssertTrue(saved.first?.items.isEmpty == true)
        XCTAssertEqual(saved.last?.items.first?.id, day.items.first?.id)
        repo.invalidate(); XCTAssertThrowsError(try repo.applyItineraryProposal(proposal))
    }

    func testGenerationUsesStubHTTPDailyWeatherAndDoesNotSave() async throws {
        let (repo, trip, place) = try fixture()
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ItineraryHTTPStub.self]
        ItineraryHTTPStub.response = data(newVisit)
        let client = BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "https://example.com"),
            session: URLSession(configuration: config),
            bearerToken: { "stub" },
        )
        let weather = StubItineraryWeather()
        let service = BackendItineraryGenerationService(
            client: client,
            repository: repo,
            weatherService: weather,
            directions: QualityStubDirections(),
        )
        let proposal = try await service.generate(
            tripID: trip.id,
            destinationID: place.destinationID,
            timeZoneID: "UTC",
            settings: settings(),
        )
        XCTAssertEqual(proposal.days.first?.items.first?.title, place.name)
        XCTAssertEqual(ItineraryHTTPStub.lastPath, "/api/v1/ai/itinerary")
        XCTAssertTrue(try repo.itineraryDays(tripID: trip.id, destinationID: place.destinationID).isEmpty)
        client.invalidate()
    }

    func testWeatherPayloadAndDisabledOptions() async throws {
        let (repo, trip, place) = try fixture()
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ItineraryHTTPStub.self]
        ItineraryHTTPStub.response = data(newVisit.replacingOccurrences(
            of: #"}],"omittedActivityRefs"#,
            with: #"},{"date":"2026-12-11","activities":[]}],"omittedActivityRefs"#,
        ))
        let client = BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "https://example.com"),
            session: URLSession(configuration: config),
            bearerToken: { "stub" },
        )
        let weather = StubItineraryWeather()
        let service = BackendItineraryGenerationService(
            client: client,
            repository: repo,
            weatherService: weather,
            directions: QualityStubDirections(),
        )
        _ = try await service.generate(
            tripID: trip.id,
            destinationID: place.destinationID,
            timeZoneID: "UTC",
            settings: settings(.entireStay),
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: ItineraryHTTPStub.requestBody) as? [String: Any])
        let days = try XCTUnwrap(root["weather"] as? [[String: Any]])
        XCTAssertEqual(Set(days.compactMap { $0["source"] as? String }), ["historicalEstimate", "forecast"])
        XCTAssertNil(
            days
                .first { ($0["source"] as? String) == "historicalEstimate" }?["precipitationProbabilityPercent"],
        )
        XCTAssertEqual(
            days.first { ($0["source"] as? String) == "forecast" }?["precipitationProbabilityPercent"] as? Double,
            30,
        )
        XCTAssertEqual(weather.calls, 1)
        let disabled = ItineraryGenerationSettings(
            scope: .entireStay,
            selectedDate: nil,
            language: "en",
            options: .init(
                weatherConditions: false,
                accommodationLocation: false,
                placePriorities: false,
                minimizeTravelTime: false,
            ),
        )
        _ = try await service.generate(
            tripID: trip.id,
            destinationID: place.destinationID,
            timeZoneID: "UTC",
            settings: disabled,
        )
        let masked = try XCTUnwrap(JSONSerialization.jsonObject(with: ItineraryHTTPStub.requestBody) as? [String: Any])
        XCTAssertTrue(masked["weather"] is NSNull); XCTAssertTrue(masked["accommodation"] is NSNull)
        XCTAssertNil((masked["places"] as? [[String: Any]])?.first?["priority"])
        XCTAssertEqual(weather.calls, 1)
        client.invalidate()
    }

    func testNotesStaleRejectionAndRollbackAfterScopedRecordsCleared() throws {
        let (repo, trip, place) = try fixture()
        let outsideItem = ItineraryItem(title: "Outside")
        let outside = ItineraryDay(
            destinationID: place.destinationID,
            date: "2026-12-11",
            timeZoneID: "UTC",
            notes: "Keep outside",
            items: [outsideItem],
        )
        let inside = ItineraryDay(
            destinationID: place.destinationID,
            date: "2026-12-10",
            timeZoneID: "UTC",
            notes: "Keep inside",
        )
        try repo.saveItineraryDay(outside, tripID: trip.id); try repo.saveItineraryDay(inside, tripID: trip.id)
        let proposal = try ItineraryProposalValidator().proposal(data: data(newVisit), context: prepare(repo, trip))
        var forgedDays = proposal.days; forgedDays[0].items[0].id = outsideItem.id
        let invalidIdentity = ItineraryProposal(
            input: proposal.input,
            settings: proposal.settings,
            fingerprint: proposal.fingerprint,
            days: forgedDays,
            changes: [],
            warningCodes: [],
            responseData: proposal.responseData,
        )
        XCTAssertThrowsError(try repo.applyItineraryProposal(invalidIdentity))
        XCTAssertEqual(try repo.itineraryDays(tripID: trip.id, destinationID: place.destinationID), [inside, outside])
        try repo.saveItineraryNotes("Edited since preview", day: inside, tripID: trip.id)
        XCTAssertThrowsError(try repo.applyItineraryProposal(proposal))
        XCTAssertEqual(
            try repo.itineraryDays(tripID: trip.id, destinationID: place.destinationID).first?.notes,
            "Edited since preview",
        )
    }

    func testSessionLifetimeRejectsLateProposal() async throws {
        let (repo, trip, _) = try fixture()
        let proposal = try ItineraryProposalValidator().proposal(data: data(newVisit), context: prepare(repo, trip))
        let base = LateItineraryService(proposal: proposal)
        let lifetime = SessionLifetime()
        let client = BackendHTTPClient(configuration: BackendConfiguration(baseURL: "https://example.com"))
        let deps = AppDependencies(
            backendHTTPClient: client,
            packingListGenerationService: UnusedPacking(),
            weatherService: StubItineraryWeather(),
            tripRepository: repo,
            locationSearchService: PreviewLocationSearchService(),
            itineraryGenerationService: base,
        ).scoped(to: lifetime)
        let service = try XCTUnwrap(deps.itineraryGenerationService)
        let task = Task { try await service.generate(
            tripID: trip.id,
            destinationID: proposal.input.destination.id,
            timeZoneID: "UTC",
            settings: settings(),
        ) }
        while base.continuation == nil {
            await Task.yield()
        }
        deps.invalidate(); base.continuation?.resume(returning: proposal)
        do { _ = try await task.value; XCTFail("Accepted late proposal") } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertThrowsError(try repo.applyItineraryProposal(proposal))
    }
}

@MainActor private final class StubItineraryWeather: WeatherService {
    var calls = 0
    func weather(for _: DestinationPlan, calendar _: Calendar) async throws -> StayWeather {
        calls += 1
        return StayWeather(
            timezone: "UTC",
            days: [
                DailyWeather(
                    date: "2026-12-10",
                    source: .historicalEstimate,
                    values: [.minimumTemperature: WeatherValue(
                        value: 2,
                        source: .historicalEstimate,
                        observationDates: [],
                        sampleCount: 1,
                        expectedSamples: 3,
                    )],
                    historicalRainFrequency: 0.2,
                ),
                DailyWeather(
                    date: "2026-12-11",
                    source: .forecast,
                    values: [.precipitationProbability: WeatherValue(
                        value: 30,
                        source: .forecast,
                        observationDates: [],
                        sampleCount: 1,
                        expectedSamples: 1,
                    )],
                ),
            ],
            issues: [],
        )
    }
}

@MainActor private struct UnusedPacking: PackingListGenerationService {
    func generate(
        for _: TripPlan,
        scope _: PackingListScope,
        plannedActivities _: [UUID: [String]],
        language _: String,
        activities _: [PackingActivity],
        calendar _: Calendar,
    ) async throws -> Checklist { throw ItineraryGenerationError.invalidContext }
}

@MainActor private final class LateItineraryService: ItineraryGenerationService {
    let proposal: ItineraryProposal
    var continuation: CheckedContinuation<ItineraryProposal, Never>?
    init(proposal: ItineraryProposal) { self.proposal = proposal }
    func generate(
        tripID _: UUID,
        destinationID _: UUID,
        timeZoneID _: String,
        settings _: ItineraryGenerationSettings,
    ) async throws -> ItineraryProposal { await withCheckedContinuation { continuation = $0 } }
}

private final class ItineraryHTTPStub: URLProtocol {
    nonisolated(unsafe) static var response = Data()
    nonisolated(unsafe) static var lastPath: String?
    nonisolated(unsafe) static var requestBody = Data()
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastPath = request.url?.path
        Self.requestBody = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 {
                    break
                }; Self.requestBody
                    .append(contentsOf: buffer.prefix(count))
            }
        }
        guard let url = request.url, let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"],
        ) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.response); client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
