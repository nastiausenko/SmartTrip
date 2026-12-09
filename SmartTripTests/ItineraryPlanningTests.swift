@testable import SmartTrip
import XCTest

@MainActor final class ItineraryPlanningTests: XCTestCase {
    func testInitialSelectionUsesTodayAndLeavesFutureStayUnselected() async throws {
        let calendar = Calendar.current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12)))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: now))
        let afterTomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: now))
        let current = DestinationPlan(name: "Current", arrivalDate: now, departureDate: afterTomorrow)
        let future = DestinationPlan(name: "Future", arrivalDate: tomorrow, departureDate: afterTomorrow)
        let model = ItineraryViewModel()
        let tripID = UUID()
        let days = ItineraryCalendar(timeZoneID: TimeZone.current.identifier)
        model.load(destination: current, tripID: tripID, repository: nil, now: now)
        XCTAssertEqual(model.selectedDate, days.day(now))
        model.selectedDate = days.day(tomorrow)
        model.load(destination: current, tripID: tripID, repository: nil, now: now)
        XCTAssertEqual(model.selectedDate, days.day(tomorrow), "Explicit user selection survives reload")
        model.load(destination: current, tripID: tripID, repository: nil, now: now, resetSelection: true)
        XCTAssertEqual(model.selectedDate, days.day(now))
        model.load(destination: future, tripID: tripID, repository: nil, now: now, resetSelection: true)
        XCTAssertNil(model.selectedDate)
    }

    func testRouteUsesAccommodationAndVisitOrderWithoutDuplicatingPlace() {
        let model = ItineraryPlanningModel()
        let destination = DestinationPlan(name: "City", coordinate: GeographicCoordinate(latitude: 48, longitude: 2))
        let place = SavedPlace(
            destinationID: destination.id,
            name: "Museum",
            coordinate: GeographicCoordinate(latitude: 48.1, longitude: 2),
        )
        model.places = [place]
        let home = GeographicCoordinate(latitude: 48.2, longitude: 2)
        model.accommodation = Accommodation(
            destinationID: destination.id,
            name: "Hotel",
            address: "Street",
            coordinate: home,
        )
        let first = ItineraryItem(savedPlaceID: place.id, title: "Morning", sortIndex: 0)
        let second = ItineraryItem(savedPlaceID: place.id, title: "Evening", sortIndex: 1)
        let day = ItineraryDay(
            destinationID: destination.id,
            date: "2026-12-08",
            timeZoneID: "Europe/Paris",
            items: [second, first],
        )
        XCTAssertEqual(model.stops(for: day).map(\.id), [first.id, second.id])
        XCTAssertEqual(
            model.routePoints(day: day, destination: destination),
            [home, place.coordinate, place.coordinate],
        )
        XCTAssertEqual(model.places.count, 1)
        model.accommodation = nil
        XCTAssertEqual(model.routePoints(day: day, destination: destination).first, destination.coordinate)
    }

    func testUnlocatedActivityDoesNotProduceMisleadingCompleteRouteAndFailureIsIndependent() async {
        let model = ItineraryPlanningModel()
        let destination = DestinationPlan(name: "City")
        let day = ItineraryDay(
            destinationID: destination.id,
            date: "2026-12-08",
            timeZoneID: "UTC",
            items: [ItineraryItem(title: "Custom")],
        )
        XCTAssertTrue(model.routePoints(day: day, destination: destination).isEmpty)
        let point = GeographicCoordinate(latitude: 48, longitude: 2)
        await model.calculate(points: [point, point], service: FailedDirections())
        XCTAssertNil(model.route)
        XCTAssertNotNil(model.routeMessage)
        XCTAssertEqual(day.items.count, 1)
        await model.calculate(points: [], service: FailedDirections())
        XCTAssertNil(model.routeMessage)
    }
}

@MainActor private struct FailedDirections: ItineraryDirectionsService {
    func walkingRoute(points _: [GeographicCoordinate]) async throws -> ItineraryRoute { throw ItineraryError.invalid }
}
