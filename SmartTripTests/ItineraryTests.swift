@testable import SmartTrip
import SwiftData
import XCTest

@MainActor final class ItineraryTests: XCTestCase {
    func testCalendarIncludesTransferDaysAndDSTAndRejectsInvalidValues() throws {
        let calendar = ItineraryCalendar(timeZoneID: "Europe/Kyiv")
        let formatter = ISO8601DateFormatter()
        let start = try XCTUnwrap(formatter.date(from: "2026-03-28T12:00:00Z"))
        let end = try XCTUnwrap(formatter.date(from: "2026-03-30T12:00:00Z"))
        XCTAssertEqual(
            try calendar.dates(for: DestinationPlan(name: "Kyiv", arrivalDate: start, departureDate: end)),
            ["2026-03-28", "2026-03-29", "2026-03-30"],
        )
        XCTAssertTrue(try calendar.dates(for: DestinationPlan(name: "Unknown")).isEmpty)
        XCTAssertThrowsError(try calendar.validate("2026-02-30"))
        XCTAssertThrowsError(try ItineraryItem(title: "Invalid", startMinute: 1439, durationMinutes: 2).validate())
        XCTAssertThrowsError(try calendar.dates(for: DestinationPlan(
            name: "Wrong",
            arrivalDate: end,
            departureDate: start,
        )))
    }

    func testCRUDReorderMoveNotesAndSessionInvalidation() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let destination = DestinationPlan(name: "Paris")
        let trip = TripPlan(name: "Trip", destinations: [destination])
        try repository.save(trip)
        let first = ItineraryDay(destinationID: destination.id, date: "2026-12-01", timeZoneID: "Europe/Paris")
        let second = ItineraryDay(destinationID: destination.id, date: "2026-12-02", timeZoneID: "Europe/Paris")
        try repository.saveItineraryDay(first, tripID: trip.id)
        XCTAssertTrue(try repository.itineraryDays(tripID: trip.id, destinationID: destination.id).isEmpty)
        let a = ItineraryItem(title: "Walk")
        let b = ItineraryItem(title: "Dinner", sortIndex: 1)
        try repository.saveItineraryItem(a, day: first, tripID: trip.id)
        try repository.saveItineraryItem(b, day: first, tripID: trip.id)
        try repository.moveItineraryItem(id: b.id, from: first, to: first, index: 0, tripID: trip.id)
        XCTAssertEqual(
            try repository.itineraryDays(tripID: trip.id, destinationID: destination.id).first?.items.map(\.id),
            [b.id, a.id],
        )
        try repository.moveItineraryItem(id: a.id, from: first, to: second, index: 0, tripID: trip.id)
        try repository.saveItineraryNotes("Bring water", day: second, tripID: trip.id)
        try repository.deleteItineraryItem(id: a.id, day: second, tripID: trip.id)
        XCTAssertEqual(
            try repository.itineraryDays(tripID: trip.id, destinationID: destination.id).last?.notes,
            "Bring water",
        )
        try repository.deleteTrip(id: trip.id)
        repository.invalidate()
        XCTAssertThrowsError(try repository.saveItineraryDay(first, tripID: trip.id))
    }

    func testV6MigrationAndDateChangesPreserveActivitiesAndBlockPlaceDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "test.store")
        let destination = DestinationPlan(name: "Paris")
        var trip = TripPlan(name: "Trip", destinations: [destination])
        try autoreleasepool {
            let schema = Schema(versionedSchema: TripSchemaV6.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url)],
            )
            let context = ModelContext(container)
            context.insert(TripRecord(
                id: trip.id,
                name: trip.name,
                tripDescription: nil,
                destinations: [DestinationRecord(id: destination.id, name: destination.name)],
                travelersCount: 1,
            ))
            try context.save()
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            let place = SavedPlace(
                destinationID: destination.id,
                name: "Museum",
                coordinate: GeographicCoordinate(latitude: 48, longitude: 2),
            )
            try repository.savePlace(place, tripID: trip.id)
            let day = ItineraryDay(destinationID: destination.id, date: "2026-12-01", timeZoneID: "Europe/Paris")
            try repository.saveItineraryItem(
                ItineraryItem(savedPlaceID: place.id, title: place.name),
                day: day,
                tripID: trip.id,
            )
            XCTAssertThrowsError(try repository.deletePlace(
                id: place.id,
                tripID: trip.id,
                destinationID: destination.id,
            ))
            trip.destinations[0].arrivalDate = Date(timeIntervalSince1970: 1_800_000_000)
            try repository.save(trip)
            XCTAssertEqual(
                try repository.itineraryDays(tripID: trip.id, destinationID: destination.id).first?.items.count,
                1,
            )
            XCTAssertThrowsError(try repository.saveItineraryDay(
                ItineraryDay(
                    destinationID: destination.id,
                    date: "2020-01-01",
                    timeZoneID: "Europe/Paris",
                    notes: "Outside",
                ),
                tripID: trip.id,
            ))
            trip.destinations = []
            try repository.save(trip)
        }
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.destinations.count, 0)
        XCTAssertEqual(try ModelContext(repository.container).fetchCount(FetchDescriptor<ItineraryDayRecord>()), 0)
    }
}
