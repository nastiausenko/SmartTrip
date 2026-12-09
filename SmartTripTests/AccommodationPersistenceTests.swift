@testable import SmartTrip
import SwiftData
import XCTest

@MainActor
final class AccommodationPersistenceTests: XCTestCase {
    private func accommodation(for destination: DestinationPlan, id: UUID = UUID()) -> Accommodation {
        Accommodation(
            id: id,
            destinationID: destination.id,
            name: "Hotel",
            address: "10 Main Street",
            coordinate: GeographicCoordinate(latitude: 48.85, longitude: 2.35),
        )
    }

    func testOwnershipValidationAndSingleAccommodationAreAtomic() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let first = DestinationPlan(name: "Paris")
        let second = DestinationPlan(name: "Rome")
        let trip = TripPlan(name: "Europe", destinations: [first, second])
        let other = TripPlan(name: "Other")
        try repository.save(trip)
        try repository.save(other)
        let original = accommodation(for: first)
        try repository.saveAccommodation(original, tripID: trip.id)
        XCTAssertThrowsError(try repository.saveAccommodation(original, tripID: other.id))
        XCTAssertThrowsError(try repository.saveAccommodation(
            accommodation(for: second, id: original.id),
            tripID: trip.id,
        ))
        XCTAssertThrowsError(try repository.saveAccommodation(accommodation(for: first), tripID: trip.id))
        var invalid = original
        invalid.address = " "
        XCTAssertThrowsError(try repository.saveAccommodation(invalid, tripID: trip.id))
        invalid = original
        invalid.coordinate = GeographicCoordinate(latitude: .nan, longitude: 0)
        XCTAssertThrowsError(try repository.saveAccommodation(invalid, tripID: trip.id))
        XCTAssertEqual(try repository.accommodation(tripID: trip.id, destinationID: first.id), original)
        XCTAssertNil(try repository.accommodation(tripID: trip.id, destinationID: second.id))
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<AccommodationRecord>()), 1)
    }

    func testTripEditsPreserveAccommodationAndOwnerDeletionCascades() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let first = DestinationPlan(name: "Paris")
        let second = DestinationPlan(name: "Rome")
        var trip = TripPlan(name: "Europe", destinations: [first, second])
        try repository.save(trip)
        let original = accommodation(for: first)
        try repository.saveAccommodation(original, tripID: trip.id)
        try repository.saveAccommodation(accommodation(for: second), tripID: trip.id)
        // A TripPlan fetched before the accommodation edit must not overwrite its module data.
        trip.name = "Updated trip"
        try repository.save(trip)
        XCTAssertEqual(try repository.accommodation(tripID: trip.id, destinationID: first.id), original)
        var edited = original
        edited.name = "New hotel"
        edited.coordinate = GeographicCoordinate(latitude: 48.9, longitude: 2.4)
        try repository.saveAccommodation(edited, tripID: trip.id)
        XCTAssertEqual(try repository.accommodation(tripID: trip.id, destinationID: first.id), edited)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<AccommodationRecord>()), 2)
        trip.destinations.removeAll { $0.id == first.id }
        try repository.save(trip)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<AccommodationRecord>()), 1)
        try repository.deleteTrip(id: trip.id)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<AccommodationRecord>()), 0)
    }

    func testV3MigrationPreservesGraphAndAccommodationSurvivesReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "trip.store")
        let tripID = UUID()
        let destinationID = UUID()
        let checklistID = UUID()
        let photo = Data(repeating: 42, count: 1_100_000)
        try autoreleasepool {
            let schema = Schema(versionedSchema: TripSchemaV3.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url)],
            )
            let context = ModelContext(container)
            let place = TripSchemaV2.Place(name: "Museum", latitude: 48.8, longtitude: 2.3, category: .museum)
            let destination = TripSchemaV2.Destination(
                id: destinationID,
                name: "Paris",
                places: [place],
                country: "France",
                sortIndex: 0,
                latitude: 48.85,
                longitude: 2.35,
            )
            context.insert(TripSchemaV2.Trip(
                id: tripID,
                name: "Europe",
                tripDescription: "Keep",
                destinations: [destination],
                travelersCount: 2,
                coverPhotoData: photo,
                budgetAmount: 1000,
                budgetCurrencyCode: "EUR",
                notes: [TripSchemaV2.Note(text: "Keep note")],
            ))
            let checklist = ChecklistRecord(
                id: checklistID,
                tripID: tripID,
                name: "Packing",
                description: "Keep list",
                type: "packing",
                sortIndex: 0,
            )
            checklist.items = [ChecklistItemRecord(
                item: ChecklistItem(name: "Shoes", isGeneral: false, destinationIDs: [destinationID]),
                sortIndex: 0,
            )]
            context.insert(checklist)
            try context.save()
        }
        var saved: Accommodation?
        try autoreleasepool {
            let container = try TripPersistence.makeContainer(url: url)
            let repository = SwiftDataTripRepository(container: container)
            let trip = try XCTUnwrap(repository.fetchTrip(id: tripID))
            XCTAssertEqual(trip.coverPhotoData, photo)
            XCTAssertEqual(trip.budgetAmount, 1000)
            XCTAssertEqual(trip.budgetCurrencyCode, "EUR")
            XCTAssertEqual(trip.destinations.map(\.id), [destinationID])
            XCTAssertEqual(trip.destinations.first?.coordinate, GeographicCoordinate(latitude: 48.85, longitude: 2.35))
            XCTAssertEqual(trip.checklists.first?.id, checklistID)
            XCTAssertEqual(trip.checklists.first?.items.first?.destinationIDs, [destinationID])
            let context = ModelContext(container)
            XCTAssertEqual(try context.fetch(FetchDescriptor<NoteRecord>()).map(\.text), ["Keep note"])
            XCTAssertEqual(try context.fetch(FetchDescriptor<PlaceRecord>()).first?.longitude, 2.3)
            XCTAssertNil(try repository.accommodation(tripID: tripID, destinationID: destinationID))
            let destination = try XCTUnwrap(trip.destinations.first)
            let value = accommodation(for: destination)
            try repository.saveAccommodation(value, tripID: tripID)
            saved = value
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            XCTAssertEqual(try repository.accommodation(tripID: tripID, destinationID: destinationID), saved)
            try repository.deleteAccommodation(tripID: tripID, destinationID: destinationID)
        }
        try autoreleasepool {
            let container = try TripPersistence.makeContainer(url: url)
            let repository = SwiftDataTripRepository(container: container)
            XCTAssertNil(try repository.accommodation(tripID: tripID, destinationID: destinationID))
            XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<AccommodationRecord>()), 0)
            XCTAssertEqual(try repository.fetchTrip(id: tripID)?.checklists.first?.id, checklistID)
        }
    }

    func testSessionIsolationAndInvalidationApplyToAccommodation() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LocalDataSession(factory: LocalStoreFactory(
            root: root,
            legacyURL: root.appending(path: "absent.store"),
        ))
        session.switchStore(to: .guest)
        let guest = try XCTUnwrap(session.dependencies)
        let destination = DestinationPlan(name: "Paris")
        let trip = TripPlan(name: "Guest", destinations: [destination])
        try guest.tripRepository.save(trip)
        let guestAccommodation = try XCTUnwrap(guest.accommodationRepository)
        let value = accommodation(for: destination)
        try guestAccommodation.saveAccommodation(value, tripID: trip.id)
        session.switchStore(to: .account(projectID: "dev", uid: "A"))
        XCTAssertThrowsError(try guestAccommodation.saveAccommodation(value, tripID: trip.id))
        XCTAssertThrowsError(try guestAccommodation.deleteAccommodation(tripID: trip.id, destinationID: destination.id))
        let account = try XCTUnwrap(session.dependencies)
        try account.tripRepository.save(trip)
        XCTAssertNil(try account.accommodationRepository?.accommodation(tripID: trip.id, destinationID: destination.id))
        session.switchStore(to: .guest)
        XCTAssertEqual(
            try session.dependencies?.accommodationRepository?
                .accommodation(tripID: trip.id, destinationID: destination.id),
            value,
        )
    }
}
