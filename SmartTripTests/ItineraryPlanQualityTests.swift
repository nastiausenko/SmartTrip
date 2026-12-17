@testable import SmartTrip
import XCTest

@MainActor struct QualityStubDirections: ItineraryDirectionsService {
    func walkingRoute(points _: [GeographicCoordinate]) async throws -> ItineraryRoute {
        .init(paths: [], distanceMeters: 1000, travelSeconds: 1800)
    }
}

@MainActor final class ItineraryPlanQualityTests: XCTestCase {
    func testCandidateCapacityScalesForOneFourSevenDays() {
        XCTAssertEqual(ItineraryPlanQuality.candidateTarget(days: 1), 6)
        XCTAssertEqual(ItineraryPlanQuality.candidateTarget(days: 4), 24)
        XCTAssertEqual(ItineraryPlanQuality.candidateTarget(days: 7), 42)
    }

    func testPlanningWeatherDoesNotRequireUnsentWindOrPrecipitation() {
        let value = WeatherValue(value: 10, source: .forecast, observationDates: [], sampleCount: 1, expectedSamples: 1)
        let day = DailyWeather(
            date: "2026-12-08",
            source: .forecast,
            values: [.minimumTemperature: value, .maximumTemperature: value, .condition: value],
        )
        XCTAssertTrue(ItineraryPlanQuality.weatherComplete(day))
        XCTAssertFalse(ItineraryPlanQuality.weatherComplete(.init(date: day.date, source: .forecast, values: [:])))
    }

    func testMultiDayCompletionAndRouteConflicts() async throws {
        for count in [1, 4, 7] {
            let date = try XCTUnwrap(WeatherPlanning.parse("2026-12-10"))
            let destination = DestinationPlan(
                name: "City",
                arrivalDate: date,
                departureDate: date.addingTimeInterval(Double(count - 1) * 86400),
            )
            let recommendations = (0 ..< (count * 4)).map { i in ItineraryItem(
                title: "Museum \(i)",
                placeCoordinate: GeographicCoordinate(latitude: 48 + Double(i) / 1000, longitude: 2),
                placeCategory: .museum,
                providerPlaceID: "id\(i)",
                isAISuggested: true,
            ) }
            let input = ItineraryGenerationInput(
                repositoryScopeID: UUID(),
                tripID: UUID(),
                destination: destination,
                tripStartDate: nil,
                tripEndDate: nil,
                places: [],
                days: [],
                accommodation: nil,
                timeZoneID: "UTC",
            )
            let settings = ItineraryGenerationSettings(
                scope: .entireStay,
                selectedDate: nil,
                language: "en",
                options: .init(weatherConditions: false),
                placeSelection: .recommendedPlaces,
            )
            let context = try ItineraryContextBuilder().prepare(
                input,
                settings: settings,
                recommendations: recommendations,
            )
            let empty: [String: Any] = [
                "days": context.targetDates.sorted().map { ["date": $0, "activities": []] as [String: Any] },
                "warnings": [],
                "omittedActivityRefs": [],
            ]
            let result = try await ItineraryPlanQuality().evaluate(
                data: JSONSerialization.data(withJSONObject: empty),
                context: context,
                directions: QualityStubDirections(),
            )
            let proposal = try ItineraryProposalValidator().proposal(data: result, context: context)
            XCTAssertEqual(proposal.days.count, count)
            XCTAssertTrue(proposal.days.allSatisfy { $0.items.count == 4 })
            XCTAssertEqual(Set(proposal.days.flatMap(\.items).compactMap(\.providerPlaceID)).count, count * 4)
            XCTAssertFalse(proposal.warningCodes.contains("travelTimeUnverified"))
            for day in proposal.days {
                for j in 1 ..< day.items.count {
                    XCTAssertGreaterThanOrEqual(
                        try XCTUnwrap(day.items[j].startMinute),
                        try XCTUnwrap(day.items[j - 1].startMinute) + XCTUnwrap(day.items[j - 1].durationMinutes) + 30,
                    )
                }
            }
            if count == 1 {
                var root = try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [String: Any])
                var rows = try XCTUnwrap(root["days"] as? [[String: Any]])
                var activities = try XCTUnwrap(rows[0]["activities"] as? [[String: Any]])
                activities[1]["recommendedStartMinute"] =
                    600 // Previous visit ends at 600; walking needs another 30 minutes.
                rows[0]["activities"] = activities; root["days"] = rows
                let corrected = try await ItineraryPlanQuality().evaluate(
                    data: JSONSerialization.data(withJSONObject: root),
                    context: context,
                    directions: QualityStubDirections(),
                )
                let checked = try ItineraryProposalValidator().proposal(data: corrected, context: context)
                XCTAssertEqual(checked.days[0].items[1].startMinute, 630)
            }
            let sparse = try ItineraryContextBuilder().prepare(
                input,
                settings: settings,
                recommendations: Array(recommendations.prefix(1)),
            )
            let sparseData = try await ItineraryPlanQuality().evaluate(
                data: JSONSerialization.data(withJSONObject: empty),
                context: sparse,
                directions: QualityStubDirections(),
            )
            XCTAssertTrue(
                try ItineraryProposalValidator().proposal(data: sparseData, context: sparse).warningCodes
                    .contains("limitedCapacity"),
            )
        }
    }
}
