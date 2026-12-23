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

    func testContextDeduplicatesRecommendationsUsingItineraryIdentity() throws {
        let date = try XCTUnwrap(WeatherPlanning.parse("2026-12-10"))
        let input = ItineraryGenerationInput(
            repositoryScopeID: UUID(), tripID: UUID(),
            destination: DestinationPlan(name: "City", arrivalDate: date, departureDate: date),
            tripStartDate: nil, tripEndDate: nil, places: [], days: [], accommodation: nil, timeZoneID: "UTC"
        )
        let first = ItineraryItem(title: "Museum", placeCoordinate: .init(latitude: 0, longitude: 0),
                                  placeCategory: .museum, providerPlaceID: "first", isAISuggested: true)
        let sameProvider = ItineraryItem(title: "Other title", placeCoordinate: .init(latitude: 0, longitude: 0),
                                         placeCategory: .museum, providerPlaceID: "first", isAISuggested: true)
        // These candidates are over 30m apart but identify the same place under itinerary's existing rules.
        let nearby = ItineraryItem(title: "MUSEUM", placeCoordinate: .init(latitude: 0.000199, longitude: 0.000199),
                                   placeCategory: .museum, providerPlaceID: "second", isAISuggested: true)
        let distinct = ItineraryItem(title: "Museum", placeCoordinate: .init(latitude: 1, longitude: 1),
                                    placeCategory: .museum, providerPlaceID: "third", isAISuggested: true)
        let settings = ItineraryGenerationSettings(scope: .entireStay, selectedDate: nil, language: "en",
                                                   options: .init(weatherConditions: false), placeSelection: .recommendedPlaces)
        let builder = ItineraryContextBuilder()
        let context = try builder.prepare(input, settings: settings, recommendations: [first, sameProvider, nearby, distinct])
        XCTAssertEqual(context.request.places.count, 2)
        XCTAssertEqual(context.recommendations, [first, distinct])
        XCTAssertTrue(context.request.places.allSatisfy(\.isRecommendation))
        let unique = try builder.prepare(input, settings: settings, recommendations: [first, distinct])
        XCTAssertEqual(context.fingerprint, unique.fingerprint)
    }

    func testCompletionDoesNotExceedDailyCapacityAfterLongVisit() async throws {
        let date = try XCTUnwrap(WeatherPlanning.parse("2026-12-10"))
        let input = ItineraryGenerationInput(
            repositoryScopeID: UUID(), tripID: UUID(),
            destination: DestinationPlan(name: "City", arrivalDate: date, departureDate: date),
            tripStartDate: nil, tripEndDate: nil, places: [], days: [], accommodation: nil, timeZoneID: "UTC"
        )
        let recommendations = (0 ..< 4).map { index in
            ItineraryItem(title: "Museum \(index)",
                          placeCoordinate: GeographicCoordinate(latitude: 48 + Double(index) / 1000, longitude: 2),
                          placeCategory: .museum, providerPlaceID: "id\(index)", isAISuggested: true)
        }
        let context = try ItineraryContextBuilder().prepare(
            input,
            settings: .init(scope: .entireStay, selectedDate: nil, language: "en",
                            options: .init(weatherConditions: false), placeSelection: .recommendedPlaces),
            recommendations: recommendations
        )
        let data = Data(#"{"days":[{"date":"2026-12-10","activities":[{"activityRef":null,"placeRef":"p1","order":0,"recommendedStartMinute":540,"recommendedDurationMinutes":360}]}],"omittedActivityRefs":[],"warnings":[]}"#.utf8)
        _ = try ItineraryProposalValidator().proposal(data: data, context: context)
        let checked = try await ItineraryPlanQuality().evaluate(data: data, context: context, directions: QualityStubDirections())
        let proposal = try ItineraryProposalValidator().proposal(data: checked, context: context)
        XCTAssertEqual(proposal.days.first?.items.count, 2)
        XCTAssertTrue(proposal.warningCodes.contains("limitedCapacity"))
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
