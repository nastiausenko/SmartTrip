@testable import SmartTrip
import XCTest

@MainActor final class ItineraryPlanningTests: XCTestCase {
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
