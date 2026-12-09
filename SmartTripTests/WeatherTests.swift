@testable import SmartTrip
import XCTest

@MainActor
final class WeatherTests: XCTestCase {
    func testSourceSelectionAcrossForecastBoundaryAndYears() throws {
        XCTAssertEqual(
            WeatherPlanning.source(day: "2026-12-06", today: "2026-12-07", forecastEnd: "2026-12-22"),
            .historical,
        )
        XCTAssertEqual(
            WeatherPlanning.source(day: "2026-12-22", today: "2026-12-07", forecastEnd: "2026-12-22"),
            .forecast,
        )
        XCTAssertEqual(
            WeatherPlanning.source(day: "2026-12-23", today: "2026-12-07", forecastEnd: "2026-12-22"),
            .historicalEstimate,
        )
        XCTAssertEqual(
            try WeatherPlanning.days(start: "2027-12-31", end: "2028-01-02"),
            ["2027-12-31", "2028-01-01", "2028-01-02"],
        )
        XCTAssertEqual(try WeatherPlanning.days(start: "2028-02-28", end: "2028-03-01").count, 3)
        XCTAssertNil(WeatherPlanning.parse("2027-02-29"))
    }

    func testRecentPastUsesModelDataUntilArchiveBoundary() {
        for day in ["2026-12-06", "2026-12-09"] {
            XCTAssertEqual(WeatherPlanning.source(day: day, today: "2026-12-10", forecastEnd: "2026-12-25", archiveEnd: "2026-12-05"), .forecast)
        }
        for day in ["2026-12-04", "2026-12-05"] {
            XCTAssertEqual(WeatherPlanning.source(day: day, today: "2026-12-10", forecastEnd: "2026-12-25", archiveEnd: "2026-12-05"), .historical)
        }
    }

    func testYesterdayIsReturnedBySingleForecastRequestAndReusesCache() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WeatherStubProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let now = try XCTUnwrap(WeatherPlanning.parse("2026-12-10"))
        let yesterday = try XCTUnwrap(WeatherPlanning.parse("2026-12-09"))
        let service = OpenMeteoWeatherService(session: session, now: { now })
        let destination = DestinationPlan(name: "Vienna", arrivalDate: yesterday, departureDate: yesterday,
                                          coordinate: GeographicCoordinate(latitude: 48.2, longitude: 16.3))
        let result = try await service.weather(for: destination, calendar: WeatherPlanning.calendar)
        let day = try XCTUnwrap(result.days.first)
        XCTAssertEqual(day.source, .forecast)
        XCTAssertEqual(day.values[.maximumTemperature]?.value, 9)
        XCTAssertTrue(day.isComplete)
        let cached = try await service.weather(for: destination, calendar: WeatherPlanning.calendar)
        XCTAssertEqual(cached.days.first?.values[.minimumTemperature]?.value, 4)
    }

    func testHistoricalAggregationKeepsCoverageAndRainFrequencySeparate() {
        func row(_ date: String, rain: Double, temperature: Double, code: Double) -> DailyWeather {
            DailyWeather(date: date, source: .historical, values: [
                .precipitation: WeatherValue(
                    value: rain,
                    source: .historical,
                    observationDates: [date],
                    sampleCount: 1,
                    expectedSamples: 1,
                ),
                .minimumTemperature: WeatherValue(
                    value: temperature,
                    source: .historical,
                    observationDates: [date],
                    sampleCount: 1,
                    expectedSamples: 1,
                ),
                .condition: WeatherValue(
                    value: code,
                    source: .historical,
                    observationDates: [date],
                    sampleCount: 1,
                    expectedSamples: 1,
                ),
            ])
        }
        let result = WeatherPlanning.aggregate(
            day: "2028-02-29",
            observations: [
                row("2024-02-29", rain: 2, temperature: 4, code: 3),
                row("2020-02-29", rain: 0, temperature: 8, code: 3),
            ],
            expected: 5,
        )
        XCTAssertEqual(result.values[.minimumTemperature]?.value, 6)
        XCTAssertEqual(result.values[.condition]?.value, 3)
        XCTAssertEqual(result.values[.minimumTemperature]?.sampleCount, 2)
        XCTAssertEqual(result.values[.minimumTemperature]?.expectedSamples, 5)
        XCTAssertEqual(result.values[.minimumTemperature]?.observationDates, ["2024-02-29", "2020-02-29"])
        XCTAssertNil(result.values[.precipitationProbability])
        XCTAssertEqual(result.historicalRainFrequency, 0.5)
        XCTAssertFalse(result.isComplete)
    }

    func testIncompleteResponsePreservesNullsAndRejectsMisalignedArrays() throws {
        let json = #"{"timezone":"Europe/Kyiv","daily":{"time":["2026-12-07","2026-12-08"],"temperature_2m_min":[2,null],"precipitation_sum":[null,1]}}"#
        let response = try JSONDecoder().decode(OpenMeteoResponse.self, from: Data(json.utf8))
        let rows = response.rows(source: .forecast)
        XCTAssertEqual(rows.count, 2)
        XCTAssertNil(rows[0].values[.precipitation])
        XCTAssertNil(rows[1].values[.minimumTemperature])
        XCTAssertFalse(rows[0].isComplete)
        let malformed = json.replacingOccurrences(of: "[2,null]", with: "[2]")
        XCTAssertThrowsError(try JSONDecoder().decode(OpenMeteoResponse.self, from: Data(malformed.utf8)))
    }
}

private final class WeatherStubProtocol: URLProtocol {
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url,
              url.host == "api.open-meteo.com",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.contains(where: { $0.name == "past_days" && $0.value == "5" }),
              items.contains(where: { $0.name == "precipitation_unit" && $0.value == "mm" }),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json = #"{"timezone":"Europe/Vienna","daily":{"time":["2026-12-09"],"temperature_2m_min":[4],"temperature_2m_max":[9],"precipitation_sum":[1],"weather_code":[3],"wind_speed_10m_max":[10]}}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
