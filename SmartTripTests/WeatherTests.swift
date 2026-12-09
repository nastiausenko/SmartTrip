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
