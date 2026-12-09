@testable import SmartTrip
import SwiftData
import XCTest

@MainActor
final class TripRepositoryTests: XCTestCase {
    func testMinimalTripAndOrderedCoordinatesRoundTrip() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        var minimal = TripPlan(name: "Idea")
        try repository.save(minimal)
        minimal = try XCTUnwrap(repository.fetchTrip(id: minimal.id))
        XCTAssertEqual(try repository.fetchTrip(id: minimal.id), minimal)

        var trip = minimal
        trip.destinations = [
            DestinationPlan(name: "Rome", coordinate: GeographicCoordinate(latitude: 41.9, longitude: 12.5)),
            DestinationPlan(name: "Paris", coordinate: GeographicCoordinate(latitude: 48.86, longitude: 2.35)),
            DestinationPlan(name: "Rome"),
        ]
        try repository.save(trip)
        XCTAssertEqual(try repository.fetchTrip(id: trip.id), trip)
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TripRecord>()), 1)
        let stops = try context.fetch(FetchDescriptor<DestinationRecord>())
            .sorted { ($0.sortIndex ?? -1) < ($1.sortIndex ?? -1) }
        XCTAssertEqual(stops.map(\.sortIndex), [0, 1, 2])
        XCTAssertEqual(stops.map(\.stableID), trip.destinations.map(\.id))
    }

    func testUpdatePreservesNotesPlacesAndDoesNotWriteDraftChanges() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let stop = DestinationRecord(
            name: "Rome",
            places: [PlaceRecord(name: "Museum", latitude: 1, longitude: 2, category: .museum)],
            sortIndex: 0,
        )
        let record = TripRecord(
            name: "Original",
            tripDescription: nil,
            destinations: [stop],
            travelersCount: 1,
            notes: [NoteRecord(text: "Keep me")],
        )
        context.insert(record)
        try context.save()
        let repository = SwiftDataTripRepository(container: container)
        let id = try XCTUnwrap(record.stableID)
        var draft = try XCTUnwrap(repository.fetchTrip(id: id))
        draft.name = "Updated"
        draft.destinations[0].name = "Renamed stop"
        XCTAssertEqual(try repository.fetchTrip(id: id)?.name, "Original")
        try repository.save(draft)
        XCTAssertEqual(try repository.fetchTrip(id: id), draft)
        let saved = ModelContext(container)
        XCTAssertEqual(try saved.fetch(FetchDescriptor<NoteRecord>()).map(\.text), ["Keep me"])
        XCTAssertEqual(try saved.fetch(FetchDescriptor<PlaceRecord>()).map(\.name), ["Museum"])
    }

    func testReorderAndRemoveStopCascadesOnlyItsPlaces() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let stops = ["First", "Second", "Third"].enumerated().map { index, name in
            DestinationRecord(
                name: name,
                places: [PlaceRecord(name: name, latitude: 0, longitude: 0, category: .landmark)],
                sortIndex: index,
            )
        }
        let record = TripRecord(name: "Route", tripDescription: nil, destinations: stops, travelersCount: 1)
        context.insert(record)
        try context.save()
        let repository = SwiftDataTripRepository(container: container)
        var trip = try XCTUnwrap(repository.fetchTrip(id: XCTUnwrap(record.stableID)))
        trip.destinations = [trip.destinations[2], trip.destinations[0]]
        try repository.save(trip)
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.destinations.map(\.name), ["Third", "First"])
        let saved = ModelContext(container)
        XCTAssertEqual(try Set(saved.fetch(FetchDescriptor<PlaceRecord>()).map(\.name)), ["First", "Third"])
        XCTAssertEqual(try saved.fetchCount(FetchDescriptor<DestinationRecord>()), 2)
    }

    func testFailureRollsBackOnlyItsOwnContext() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        var first = TripPlan(name: "First", destinations: [DestinationPlan(name: "First stop")])
        var second = TripPlan(name: "Second", destinations: [DestinationPlan(name: "Second stop")])
        try repository.save(first)
        first = try XCTUnwrap(repository.fetchTrip(id: first.id))
        try repository.save(second)
        second = try XCTUnwrap(repository.fetchTrip(id: second.id))
        let unrelatedContext = ModelContext(container)
        unrelatedContext.autosaveEnabled = false
        let unsaved = TripRecord(name: "Unsaved", tripDescription: nil, travelersCount: 1)
        unrelatedContext.insert(unsaved)

        var invalid = first
        invalid.destinations[0].name = "Must roll back"
        invalid.destinations.append(second.destinations[0])
        XCTAssertThrowsError(try repository.save(invalid)) {
            XCTAssertEqual($0 as? TripRepositoryError, .destinationBelongsToAnotherTrip)
        }
        XCTAssertEqual(try repository.fetchTrip(id: first.id), first)
        XCTAssertEqual(try repository.fetchTrip(id: second.id), second)
        XCTAssertTrue(unrelatedContext.hasChanges)
        XCTAssertFalse(unsaved.isDeleted)
        XCTAssertEqual(try repository.fetchTrips().count, 2)
        try unrelatedContext.save()
        XCTAssertEqual(try repository.fetchTrips().count, 3)
    }

    func testInvalidInputDoesNotCreateRecords() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        XCTAssertThrowsError(try repository.save(TripPlan(name: " \n ")))
        let stop = DestinationPlan(name: "Stop")
        XCTAssertThrowsError(try repository.save(TripPlan(name: "Duplicate", destinations: [stop, stop])))
        let invalidCoordinate = DestinationPlan(
            name: "Stop",
            coordinate: GeographicCoordinate(latitude: 91, longitude: 0),
        )
        XCTAssertThrowsError(try repository.save(TripPlan(name: "Invalid", destinations: [invalidCoordinate])))
        XCTAssertTrue(try repository.fetchTrips().isEmpty)
    }

    func testRepositoryDeleteCascadesAndKeepsOtherTrip() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        var first = TripPlan(name: "Delete", destinations: [DestinationPlan(name: "Delete stop")])
        var other = TripPlan(name: "Keep", destinations: [DestinationPlan(name: "Keep stop")])
        try repository.save(first)
        first = try XCTUnwrap(repository.fetchTrip(id: first.id))
        try repository.save(other)
        other = try XCTUnwrap(repository.fetchTrip(id: other.id))
        try repository.deleteTrip(id: first.id)
        XCTAssertNil(try repository.fetchTrip(id: first.id))
        XCTAssertEqual(try repository.fetchTrips(), [other])
        XCTAssertEqual(
            try ModelContext(container).fetch(FetchDescriptor<DestinationRecord>()).map(\.name),
            ["Keep stop"],
        )
        XCTAssertThrowsError(try repository.deleteTrip(id: first.id)) {
            XCTAssertEqual($0 as? TripRepositoryError, .tripNotFound)
        }
    }
}
