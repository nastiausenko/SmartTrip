@testable import SmartTrip
import XCTest

@MainActor
final class PackingListGenerationServiceTests: XCTestCase {
    private let validResponse = #"{"items":[{"name":"Shirt","category":"Clothing","quantity":2,"destinationRefs":[]}]}"#

    override func tearDown() {
        PackingStubProtocol.handler = nil
        PackingStubProtocol.onStop = nil
        super.tearDown()
    }

    private func service(
        weather: any WeatherService? = nil,
        timeout: Duration = .seconds(5),
        token: String? = "test-token",
    ) -> BackendPackingListGenerationService {
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [PackingStubProtocol.self]
        let client = BackendHTTPClient(
            configuration: BackendConfiguration(baseURL: "https://backend.invalid"),
            session: URLSession(configuration: session), bearerToken: { token },
        )
        return BackendPackingListGenerationService(
            client: client,
            weatherService: weather ?? StubWeather(),
            weatherTimeout: timeout,
        )
    }

    private func respond(_ body: String? = nil, status: Int = 200, code: String? = nil) {
        let text = body ?? validResponse
        PackingStubProtocol.handler = { _ in
            (
                status,
                ["Content-Type": code == nil ? "application/json" : "application/problem+json", "Retry-After": "12"],
                Data((code.map { "{\"code\":\"\($0)\"}" } ?? text).utf8),
            )
        }
    }

    private func date(_ value: String) throws -> Date { try XCTUnwrap(WeatherPlanning.parse(value)) }
    private func trip() -> TripPlan { TripPlan(
        name: "Private trip",
        destinations: [DestinationPlan(name: "Kyiv", country: "Ukraine")],
    ) }

    func testScopedContextIncludesOnlyRelevantDatesWeatherActivitiesAndExistingItems() async throws {
        let a = try DestinationPlan(name: "Kyiv", country: "Ukraine", arrivalDate: date("2026-12-10"),
                                    departureDate: date("2026-12-12"), coordinate: GeographicCoordinate(latitude: 50, longitude: 30))
        let b = try DestinationPlan(name: "Lviv", country: "Ukraine", arrivalDate: date("2026-12-13"),
                                    departureDate: date("2026-12-14"), coordinate: GeographicCoordinate(latitude: 49, longitude: 24))
        var trip = TripPlan(name: "Trip", destinations: [a, b])
        trip.checklists = [Checklist(name: "Packing", type: .packing, items: [
            ChecklistItem(name: "Cable", category: "Electronics", quantity: 2, isCompleted: true),
            ChecklistItem(name: "Kyiv coat", isGeneral: false, destinationIDs: [a.id]),
            ChecklistItem(name: "Lviv shoes", isGeneral: false, destinationIDs: [b.id]),
        ])]
        for scope in [PackingListScope.trip, .destination(b.id)] {
            let wholeTrip = scope == .trip
            let weather = StubWeather()
            weather.handler = { destination in
                XCTAssertTrue(wholeTrip || destination.id == b.id)
                throw WeatherError.invalidResponse
            }
            PackingStubProtocol.handler = { request in
                let body = try Self.body(request)
                XCTAssertEqual(body["scope"] as? String, wholeTrip ? "trip" : "destination")
                XCTAssertEqual(body["durationDays"] as? Int, wholeTrip ? 5 : 2)
                let stops = try XCTUnwrap(body["destinations"] as? [[String: Any]])
                XCTAssertEqual(stops.map { $0["city"] as? String }, wholeTrip ? ["Kyiv", "Lviv"] : ["Lviv"])
                XCTAssertEqual(stops.last?["plannedActivities"] as? [String], ["Museum"])
                let existing = try XCTUnwrap(body["existingItems"] as? [[String: Any]])
                XCTAssertEqual(existing.map { $0["name"] as? String }, wholeTrip ? ["Cable", "Kyiv coat", "Lviv shoes"] : ["Cable", "Lviv shoes"])
                XCTAssertEqual(existing[0]["isCompleted"] as? Bool, true)
                XCTAssertEqual(existing[0]["quantity"] as? Int, 2)
                XCTAssertEqual(existing.last?["destinationRefs"] as? [String], [wholeTrip ? "d2" : "d1"])
                return (200, [:], Data(#"{"items":[{"name":"Rain jacket","category":"Clothing","destinationRefs":["d1"]}]}"#.utf8))
            }
            let draft = try await service(weather: weather).generate(for: trip, scope: scope,
                plannedActivities: [a.id: ["Walking tour"], b.id: ["Museum"]], language: "uk",
                activities: [], calendar: WeatherPlanning.calendar)
            XCTAssertEqual(draft.items.first?.destinationIDs, [wholeTrip ? a.id : b.id])
            XCTAssertEqual(weather.calls, wholeTrip ? 2 : 1)
        }
    }

    func testDestinationWithoutDatesDoesNotInheritWholeTripDuration() async throws {
        let a = DestinationPlan(name: "Kyiv", country: "Ukraine")
        let b = DestinationPlan(name: "Lviv", country: "Ukraine")
        let trip = try TripPlan(name: "Trip", destinations: [a, b], startDate: date("2026-12-10"), endDate: date("2026-12-20"))
        PackingStubProtocol.handler = { request in
            let body = try Self.body(request)
            XCTAssertNil(body["durationDays"])
            XCTAssertNil(body["weather"])
            let stops = try XCTUnwrap(body["destinations"] as? [[String: Any]])
            XCTAssertEqual(stops.count, 1)
            XCTAssertEqual(stops[0]["city"] as? String, "Lviv")
            XCTAssertNil(stops[0]["arrivalDate"])
            XCTAssertNil(stops[0]["departureDate"])
            return (200, [:], Data(#"{"items":[]}"#.utf8))
        }
        _ = try await service().generate(for: trip, scope: .destination(b.id), plannedActivities: [:],
                                          language: "uk", activities: [], calendar: WeatherPlanning.calendar)
    }

    func testExistingNamesAreExcludedWithoutMergingDistinctEquipmentAndEmptyIsValid() async throws {
        var trip = trip()
        trip.checklists = [Checklist(name: "Packing", type: .packing,
                                     items: [ChecklistItem(name: "USB-C cable", isCompleted: true)])]
        respond(#"{"items":[{"name":" usb c CABLE ","category":"Electronics","destinationRefs":[]},{"name":"USB-C charger","category":"Electronics","destinationRefs":[]}]}"#)
        let draft = try await service().generate(for: trip, language: "en")
        XCTAssertEqual(draft.items.map(\.name), ["USB-C charger"])
        respond(#"{"items":[]}"#)
        let empty = try await service().generate(for: trip, language: "en")
        XCTAssertTrue(empty.items.isEmpty)
        do {
            _ = try await service().generate(for: trip, scope: .destination(UUID()), plannedActivities: [:],
                                             language: "en", activities: [], calendar: .current)
            XCTFail("Missing destination must not fall back to the whole trip")
        } catch PackingListGenerationError.invalidContext {}
    }

    func testPartialDatesPrivateDataExcludedAndRefsMappedToUncompletedDraft() async throws {
        let first = try DestinationPlan(name: "Kyiv", country: "Ukraine", arrivalDate: date("2026-12-10"))
        let second = try DestinationPlan(name: "Lviv", departureDate: date("2026-12-14"))
        let trip = TripPlan(
            name: "PRIVATE NAME",
            tripDescription: "PRIVATE NOTE",
            destinations: [first, second],
            coverPhotoData: Data([1, 2]),
        )
        let weather = StubWeather()
        PackingStubProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/v1/ai/packing-list")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            let body = try Self.body(request)
            XCTAssertEqual(body["language"] as? String, "uk-UA")
            XCTAssertEqual(body["durationDays"] as? Int, 5)
            XCTAssertEqual(body["activities"] as? [String], ["walking", "hiking"])
            XCTAssertNil(body["weather"])
            let destinations = try XCTUnwrap(body["destinations"] as? [[String: Any]])
            XCTAssertEqual(destinations.map { $0["ref"] as? String }, ["d1", "d2"])
            XCTAssertEqual(destinations[0]["arrivalDate"] as? String, "2026-12-10")
            XCTAssertNil(destinations[0]["departureDate"])
            XCTAssertNil(destinations[1]["arrivalDate"])
            XCTAssertEqual(destinations[1]["country"] as? String, "Unknown")
            let raw = try JSONSerialization.data(withJSONObject: body)
            let text = String(decoding: raw, as: UTF8.self)
            XCTAssertFalse(text.contains("PRIVATE"))
            XCTAssertFalse(text.contains(first.id.uuidString))
            XCTAssertFalse(text.contains("coordinate"))
            return (
                200,
                [:],
                Data(
                    #"{"items":[{"name":"Shirt","category":"Clothing","quantity":2,"destinationRefs":[]},{"name":"Walking shoes","category":"Footwear","note":null,"destinationRefs":["d1","d2"]}]}"#
                        .utf8,
                ),
            )
        }
        let draft = try await service(weather: weather).generate(
            for: trip,
            language: "uk_UA",
            activities: [.hiking, .walking, .walking],
            calendar: WeatherPlanning.calendar,
        )
        XCTAssertEqual(draft.type, .packing)
        XCTAssertTrue(draft.items.allSatisfy { !$0.isCompleted })
        XCTAssertTrue(draft.items[0].isGeneral)
        XCTAssertEqual(draft.items[1].destinationIDs, [first.id, second.id])
        XCTAssertFalse(draft.items[1].isGeneral)
        XCTAssertEqual(draft.items[1].note, "")
        XCTAssertEqual(Set(draft.items.map(\.id)).count, 2)
        XCTAssertTrue(trip.checklists.isEmpty)
        XCTAssertEqual(weather.calls, 0)
    }

    func testDurationOnlyAndAvailableDestinationRangePreserveOptionalDatesAndActivities() async throws {
        PackingStubProtocol.handler = { request in
            let body = try Self.body(request)
            XCTAssertNil(body["activities"])
            XCTAssertNil(body["weather"])
            if (body["destinations"] as? [Any])?.isEmpty == true {
                XCTAssertEqual(body["durationDays"] as? Int, 3)
            } else {
                XCTAssertEqual(body["durationDays"] as? Int, 1)
                let stops = try XCTUnwrap(body["destinations"] as? [[String: Any]])
                XCTAssertNil(stops[0]["departureDate"])
            }
            return (200, [:], Data(#"{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":[]}]}"#.utf8))
        }
        let generator = service()
        _ = try await generator.generate(
            for: TripPlan(name: "Trip", startDate: date("2026-12-10"), endDate: date("2026-12-12")),
            language: "uk",
        )
        var unknown = trip()
        unknown.destinations[0].arrivalDate = try date("2026-12-10")
        _ = try await generator.generate(for: unknown, language: "uk")
    }

    func testCalendarDatesUseGregorianAndInclusiveDaysAcrossDST() async throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Kyiv"))
        let start = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 3, day: 28)))
        let end = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 3, day: 30)))
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = local.timeZone
        PackingStubProtocol.handler = { request in
            let body = try Self.body(request)
            XCTAssertEqual(body["durationDays"] as? Int, 3)
            let destinations = try XCTUnwrap(body["destinations"] as? [[String: Any]])
            XCTAssertEqual(destinations[0]["arrivalDate"] as? String, "2026-03-28")
            return (200, [:], Data(#"{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":[]}]}"#.utf8))
        }
        _ = try await service().generate(
            for: TripPlan(name: "Trip", destinations: [DestinationPlan(
                name: "Kyiv",
                country: "Ukraine",
                arrivalDate: start,
                departureDate: end,
            )]),
            language: "en",
            calendar: buddhist,
        )
    }

    func testInvalidContextFailsBeforeWeatherOrHTTP() async throws {
        PackingStubProtocol.handler = { _ in XCTFail("Invalid context must not reach HTTP"); return nil }
        for input in try [TripPlan(name: "No context"), TripPlan(name: "Bad order", destinations: [
            DestinationPlan(name: "Kyiv", arrivalDate: date("2026-12-12")), DestinationPlan(
                name: "Lviv",
                departureDate: date("2026-12-10"),
            ),
        ])] {
            do { _ = try await service().generate(for: input, language: "uk"); XCTFail("Expected invalid context") }
            catch let error as PackingListGenerationError { XCTAssertEqual(error, .invalidContext) }
            catch is TripSchedule.Conflict {}
        }
    }

    func testWeatherSourcesCoverageProbabilityAndWeightedRainFrequency() async throws {
        func row(
            _ day: String,
            _ source: WeatherSource,
            _ values: [WeatherMetric: Double],
            count: Int = 1,
            frequency: Double? = nil,
        ) -> DailyWeather {
            DailyWeather(date: day, source: source, values: values.mapValues {
                WeatherValue(value: $0, source: source, observationDates: [], sampleCount: count, expectedSamples: 5)
            }, historicalRainFrequency: frequency)
        }
        let weather = StubWeather()
        weather.handler = { _ in StayWeather(timezone: "Europe/Kyiv", days: [
            row("2026-12-01", .historical, [.precipitation: 2, .precipitationProbability: 90]),
            row(
                "2026-12-02",
                .forecast,
                [.minimumTemperature: -2, .maximumTemperature: 4, .precipitation: 2, .precipitationProbability: 20],
            ),
            row("2026-12-03", .forecast, [.maximumTemperature: 6, .precipitationProbability: 60]),
            row("2026-12-04", .forecast, [:]),
            row("2026-12-05", .historicalEstimate, [.precipitation: 2], count: 4, frequency: 0.25),
            row("2026-12-06", .historicalEstimate, [.precipitation: 3], count: 2, frequency: 1),
        ], issues: ["Partial data"]) }
        PackingStubProtocol.handler = { request in
            let body = try Self.body(request)
            let groups = try XCTUnwrap(body["weather"] as? [[String: Any]])
            XCTAssertEqual(groups.count, 3)
            let forecast = try XCTUnwrap(groups.first { $0["source"] as? String == "forecast" })
            XCTAssertEqual(forecast["coveredDays"] as? Int, 2)
            XCTAssertEqual(forecast["totalDays"] as? Int, 3)
            XCTAssertEqual(forecast["precipitationProbabilityPercent"] as? Double, 60)
            XCTAssertNil(forecast["historicalRainFrequency"])
            XCTAssertNil(forecast["precipitationMillimeters"])
            let climate = try XCTUnwrap(groups.first { $0["source"] as? String == "historicalEstimate" })
            XCTAssertEqual(climate["historicalRainFrequency"] as? Double, 0.5)
            XCTAssertNil(climate["precipitationProbabilityPercent"])
            let historical = try XCTUnwrap(groups.first { $0["source"] as? String == "historical" })
            XCTAssertEqual(historical["historicalRainFrequency"] as? Double, 1)
            XCTAssertNil(historical["precipitationProbabilityPercent"])
            return (200, [:], Data(#"{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":[]}]}"#.utf8))
        }
        _ = try await service(weather: weather).generate(for: weatherTrip(), language: "uk")
        XCTAssertEqual(weather.calls, 1)
    }

    private func weatherTrip() throws -> TripPlan {
        try TripPlan(
            name: "Trip",
            destinations: [DestinationPlan(
                name: "Kyiv",
                country: "Ukraine",
                arrivalDate: date("2026-12-01"),
                departureDate: date("2026-12-06"),
                coordinate: GeographicCoordinate(latitude: 50, longitude: 30),
            )],
        )
    }

    func testWeatherFailureAndSlowSharedWeatherDoNotBlockGeneration() async throws {
        PackingStubProtocol.handler = { request in
            XCTAssertNil(try Self.body(request)["weather"])
            return (200, [:], Data(#"{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":[]}]}"#.utf8))
        }
        _ = try await service().generate(for: weatherTrip(), language: "uk")
        var pending: CheckedContinuation<StayWeather, Never>?
        let weather = StubWeather()
        weather.handler = { _ in await withCheckedContinuation { pending = $0 } }
        _ = try await service(weather: weather, timeout: .milliseconds(20)).generate(for: weatherTrip(), language: "uk")
        pending?.resume(returning: StayWeather(timezone: "UTC", days: [], issues: []))
    }

    func testCancellationStopsWaitingForSharedWeatherBeforeCallingBackend() async throws {
        let entered = expectation(description: "Weather started")
        var pending: CheckedContinuation<StayWeather, Never>?
        let weather = StubWeather()
        weather.handler = { _ in await withCheckedContinuation { pending = $0; entered.fulfill() } }
        PackingStubProtocol.handler = { _ in XCTFail("Cancelled generation must not call backend"); return nil }
        let generator = service(weather: weather)
        let trip = try weatherTrip()
        let task = Task { try await generator.generate(for: trip, language: "uk") }
        await fulfillment(of: [entered], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        pending?.resume(returning: StayWeather(timezone: "UTC", days: [], issues: []))
    }

    func testOttawaSixteenDaysAcceptsAllCurrentCategoriesAndNullableFields() async throws {
        let categories = ["Clothing", "Footwear", "Toiletries", "Health", "Electronics", "Accessories", "Other"]
        let items = categories.enumerated().map { index, category in
            [
                "name": "Item \(index)",
                "category": category,
                "quantity": index == 0 ? 16 : NSNull(),
                "note": NSNull(),
                "destinationRefs": index == 0 ? ["d1"] : [],
            ] as [String: Any]
        }
        let data = try JSONSerialization.data(withJSONObject: ["items": items])
        PackingStubProtocol.handler = { request in
            XCTAssertEqual(try Self.body(request)["durationDays"] as? Int, 16)
            return (200, [:], data)
        }
        let destination = DestinationPlan(name: "Ottawa", country: "Canada")
        let trip = try TripPlan(
            name: "Trip",
            destinations: [destination],
            startDate: date("2026-12-01"),
            endDate: date("2026-12-16"),
        )
        let draft = try await service().generate(for: trip, language: "uk")
        XCTAssertEqual(draft.items.map(\.category), categories)
        XCTAssertEqual(draft.items[0].quantity, 16)
        XCTAssertEqual(draft.items[0].destinationIDs, [destination.id])
        XCTAssertTrue(draft.items.dropFirst().allSatisfy(\.isGeneral))
    }

    func testInvalidProviderPayloadIsRejectedAsAWhole() async throws {
        let invalid = [
            #"{"items":[{"name":"Passport","category":"Documents","destinationRefs":[]}]}"#,
            #"{"items":[null]}"#,
            #"{"items":[{"name":"Shirt","category":"Unknown","destinationRefs":[]}]}"#,
            #"{"items":[{"name":"Shirt","category":"Clothing","quantity":0,"destinationRefs":[]}]}"#,
            #"{"items":[{"name":"Shirt","category":"Clothing","quantity":1.5,"destinationRefs":[]}]}"#,
            #"{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":["foreign"]}]}"#,
            #"{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":["d1","d1"]}]}"#,
            #"{"items":[{"name":"USB-C cable","category":"Electronics","destinationRefs":[]},{"name":"usb c CABLE","category":"Other","destinationRefs":["d1"]}]}"#,
            #"{"items":[{"name":"Shirt","category":"Clothing"}]}"#,
            #"{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":[],"isCompleted":true}]}"#,
            "{\"items\":[{\"name\":\"" + String(repeating: "x", count: 101) +
                "\",\"category\":\"Other\",\"destinationRefs\":[]}]}",
            "{\"items\":[" + Array(
                repeating: "{\"name\":\"Shirt\",\"category\":\"Clothing\",\"destinationRefs\":[]}",
                count: 61,
            ).joined(separator: ",") + "]}",
        ]
        for body in invalid {
            respond(body)
            do { _ = try await service().generate(for: trip(), language: "uk"); XCTFail("Expected invalid response") }
            catch let error as PackingListGenerationError { XCTAssertEqual(error, .invalidResponse) }
        }
    }

    func testHTTPProblemDetailsNetworkTimeoutAndCancellationMapping() async throws {
        for (status, code, expected): (Int, String, PackingListGenerationError) in [
            (400, "invalid_request", .invalidContext), (401, "unauthorized", .accessDenied),
            (422, "llm_refused", .refused), (429, "rate_limit_exceeded", .rateLimited(retryAfter: "12")),
            (502, "llm_incomplete_response", .incompleteResponse), (502, "llm_provider_rejected", .serviceUnavailable),
            (502, "llm_invalid_response", .invalidResponse), (503, "llm_unavailable", .serviceUnavailable),
            (503, "llm_quota_exceeded", .rateLimited(retryAfter: "12")), (503, "llm_not_configured", .notConfigured),
            (504, "llm_timeout", .timedOut),
        ] {
            respond(status: status, code: code)
            do { _ = try await service().generate(for: trip(), language: "uk"); XCTFail("Expected failure") }
            catch let error as PackingListGenerationError { XCTAssertEqual(error, expected) }
        }
        for (code, expected): (URLError.Code, PackingListGenerationError) in [
            (.notConnectedToInternet, .networkUnavailable),
            (.timedOut, .timedOut),
        ] {
            PackingStubProtocol.handler = { _ in throw URLError(code) }
            do { _ = try await service().generate(for: trip(), language: "uk"); XCTFail("Expected network error") }
            catch let error as PackingListGenerationError { XCTAssertEqual(error, expected) }
        }
        let entered = expectation(description: "Backend started")
        let stopped = expectation(description: "Backend stopped")
        PackingStubProtocol.handler = { _ in entered.fulfill(); return nil }
        PackingStubProtocol.onStop = { stopped.fulfill() }
        let generator = service()
        let trip = trip()
        let task = Task { try await generator.generate(for: trip, language: "uk") }
        await fulfillment(of: [entered], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 2)
    }

    private nonisolated static func body(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 2048)
            while true {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 {
                    break
                }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private final class StubWeather: WeatherService {
        var calls = 0
        var handler: ((DestinationPlan) async throws -> StayWeather)?
        func weather(for destination: DestinationPlan, calendar _: Calendar) async throws -> StayWeather {
            calls += 1
            guard let handler else {
                throw WeatherError.invalidResponse
            }
            return try await handler(destination)
        }
    }
}

private final class PackingStubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, [String: String], Data)?)?
    nonisolated(unsafe) static var onStop: (() -> Void)?
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else {
                throw URLError(.unknown)
            }
            guard let (status, headers, body) = try handler(request) else {
                return
            }
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: nil,
                headerFields: headers,
            ))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    override func stopLoading() { Self.onStop?() }
}
