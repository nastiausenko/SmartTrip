@testable import SmartTrip
import SwiftData
import XCTest

@MainActor final class ItineraryBatchTests: XCTestCase {
    func testBatchIsAtomicDeduplicatedAndSearchDoesNotSavePlaces() throws {
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        let destination = DestinationPlan(name: "Paris")
        let trip = TripPlan(name: "Trip", destinations: [destination])
        try repository.save(trip)
        let day = ItineraryDay(destinationID: destination.id, date: "2026-12-08", timeZoneID: "Europe/Paris")
        let search = ItineraryItem(
            title: "Museum",
            placeCoordinate: GeographicCoordinate(latitude: 48, longitude: 2),
            placeCategory: .museum,
            providerPlaceID: "museum",
        )
        let other = ItineraryItem(
            title: "Cafe",
            placeCoordinate: GeographicCoordinate(latitude: 48.1, longitude: 2),
            placeCategory: .cafe,
            providerPlaceID: "cafe",
        )
        var invalid = other; invalid.durationMinutes = -1
        XCTAssertThrowsError(try repository.addItineraryItems([search, invalid], day: day, tripID: trip.id))
        XCTAssertTrue(try repository.itineraryDays(tripID: trip.id, destinationID: destination.id).isEmpty)
        var duplicate = search; duplicate.id = UUID()
        try repository.addItineraryItems([search, duplicate, other], day: day, tripID: trip.id)
        try repository.addItineraryItems([duplicate], day: day, tripID: trip.id)
        let saved = try XCTUnwrap(repository.itineraryDays(tripID: trip.id, destinationID: destination.id).first)
        XCTAssertEqual(saved.items.map(\.title), ["Museum", "Cafe"])
        XCTAssertEqual(saved.items.map(\.sortIndex), [0, 1])
        XCTAssertEqual(saved.items.first?.placeCategory, .museum)
        XCTAssertEqual(saved.items.first?.placeCoordinate, search.placeCoordinate)
        XCTAssertTrue(try repository.fetchPlaces(tripID: trip.id, destinationID: destination.id).isEmpty)
        let planning = ItineraryPlanningModel()
        XCTAssertEqual(planning.stops(for: saved).count, 2)
    }

    func testSelectionSurvivesCandidateIdentityChangesAndTogglesAcrossSources() {
        let model = ItinerarySelectionModel()
        let destinationID = UUID()
        let point = GeographicCoordinate(latitude: 48, longitude: 2)
        let saved = SavedPlace(
            destinationID: destinationID,
            name: "Museum",
            coordinate: point,
            category: .museum,
            providerPlaceID: "museum",
        )
        model.toggle(model.item(for: saved))
        let search = PlaceCandidate(
            id: UUID(),
            name: "Museum",
            address: nil,
            coordinate: point,
            category: .museum,
            providerPlaceID: "museum",
        )
        let item = model.item(for: search, saved: nil)
        XCTAssertTrue(model.isSelected(item))
        XCTAssertEqual(model.selected.count, 1)
        model.toggle(item)
        XCTAssertTrue(model.selected.isEmpty)
        model.toggle(item)
        XCTAssertEqual(model.selected.first?.title, "Museum")
    }

    func testLegacyItemDecodesWithoutNewSnapshotFields() throws {
        let item = ItineraryItem(title: "Legacy walk")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        for key in ["placeCoordinate", "placeCategory", "providerPlaceID"] {
            json.removeValue(forKey: key)
        }
        let decoded = try JSONDecoder().decode(ItineraryItem.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.id, item.id)
        XCTAssertEqual(decoded.title, "Legacy walk")
        XCTAssertNil(decoded.placeCoordinate)
    }
}
