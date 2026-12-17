@testable import SmartTrip
import SwiftData
import XCTest

@MainActor
final class TripMigrationTests: XCTestCase {
    func testLegacyRelocationPreservesExternalPhotoAndBackupAndRunsOnlyOnce() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = directory.appending(path: "default.store")
        try seedUnversionedStore(at: legacy)
        let root = directory.appending(path: "scopes")
        let factory = LocalStoreFactory(root: root, legacyURL: legacy)
        let original = try Data(contentsOf: legacy)
        let migrated = try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: factory.open(.guest))
            let trips = try repository.fetchTrips()
            XCTAssertEqual(trips.count, 2)
            let trip = try XCTUnwrap(trips.first { $0.name == "Legacy Europe" })
            XCTAssertEqual(trip.coverPhotoData, Data(repeating: 65, count: 1_100_000))
            var changed = trip
            changed.name = "Edited guest"
            try repository.save(changed)
            return changed
        }
        XCTAssertEqual(try Data(contentsOf: legacy), original)
        let backup = root.appending(path: "legacy-backup/default.store")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        let backupData = try Data(contentsOf: backup)
        let reopened = try SwiftDataTripRepository(container: factory.open(.guest))
        XCTAssertEqual(try reopened.fetchTrip(id: migrated.id), migrated)
        XCTAssertEqual(try Data(contentsOf: backup), backupData)
        let account = try SwiftDataTripRepository(container: factory.open(.account(projectID: "dev", uid: "A")))
        XCTAssertTrue(try account.fetchTrips().isEmpty)
    }

    func testInterruptedPublicationRetriesFromBackupWithoutMergingLegacy() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = directory.appending(path: "default.store")
        try seedUnversionedStore(at: legacy)
        let root = directory.appending(path: "scopes")
        let factory = LocalStoreFactory(root: root, legacyURL: legacy)
        try autoreleasepool { _ = try factory.open(.guest) }
        // Recreate the on-disk state after backup commit but before guest publication.
        try FileManager.default.removeItem(at: factory.storeURL(for: .guest).deletingLastPathComponent())
        let staging = root.appending(path: "guest-staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: staging.appending(path: "default.store"))
        let repository = try SwiftDataTripRepository(container: factory.open(.guest))
        XCTAssertEqual(try repository.fetchTrips().count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "guest/migration-complete").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
    }

    func testUnversionedStoreMigrationPreservesDataAndStableIdentityAfterReopening() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "default.store")
        try seedUnversionedStore(at: url)

        let migrated: TripPlan = try autoreleasepool {
            let container = try TripPersistence.makeContainer(url: url)
            let context = ModelContext(container)
            let repository = SwiftDataTripRepository(container: container)
            let trips = try repository.fetchTrips()
            XCTAssertEqual(trips.count, 2)
            let trip = try XCTUnwrap(trips.first { $0.name == "Legacy Europe" })
            XCTAssertEqual(trip.tripDescription, "Preserve my plan")
            XCTAssertEqual(trip.startDate, Date(timeIntervalSince1970: 1_800_000_000))
            XCTAssertEqual(trip.endDate, Date(timeIntervalSince1970: 1_800_259_200))
            XCTAssertEqual(trip.travelersCount, 3)
            XCTAssertEqual(trip.coverAssetName, "Image 2")
            XCTAssertEqual(trip.coverPhotoData, Data(repeating: 65, count: 1_100_000))
            XCTAssertEqual(trip.budgetAmount, 1234.5)
            XCTAssertEqual(trip.budgetCurrencyCode, "EUR")
            XCTAssertEqual(trip.destinations.map(\.name), ["Rome", "Paris", "Undated"])
            XCTAssertEqual(Set(trip.destinations.map(\.id)).count, 3)
            XCTAssertTrue(trip.destinations.allSatisfy { $0.coordinate == nil })
            XCTAssertEqual(try context.fetch(FetchDescriptor<NoteRecord>()).map(\.text), ["Keep this note"])
            let place = try XCTUnwrap(context.fetch(FetchDescriptor<PlaceRecord>()).first)
            XCTAssertEqual(place.name, "Museum")
            XCTAssertEqual(place.longitude, 2.34)
            XCTAssertEqual(place.category, .museum)
            let paris = try XCTUnwrap(trip.destinations.first { $0.name == "Paris" })
            XCTAssertEqual(paris.country, "France")
            XCTAssertEqual(paris.coverAssetName, "Image 1")
            XCTAssertEqual(paris.arrivalDate, Date(timeIntervalSince1970: 1_800_086_400))
            return trip
        }

        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            XCTAssertEqual(try repository.fetchTrip(id: migrated.id), migrated)
            XCTAssertEqual(try repository.fetchTrips().count, 2)
        }
    }

    func testFreshStoreReopensWithOptionalDatesCoordinatesAndExplicitOrder() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "default.store")
        var trip = TripPlan(name: "Undated", destinations: [
            DestinationPlan(
                name: "Second alphabetically",
                coordinate: GeographicCoordinate(latitude: 41, longitude: 12),
            ),
            DestinationPlan(name: "First alphabetically"),
        ])
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            try repository.save(trip)
            trip = try XCTUnwrap(repository.fetchTrip(id: trip.id))
            XCTAssertEqual(trip.checklists.count, 3)
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            XCTAssertEqual(try repository.fetchTrip(id: trip.id), trip)
        }
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func seedUnversionedStore(at url: URL) throws {
        try autoreleasepool {
            let schema = Schema(TripSchemaV1.models)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url)],
            )
            let context = ModelContext(container)
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            context.insert(TripSchemaV1.Trip(
                name: "Legacy Europe",
                tripDescription: "Preserve my plan",
                destinations: [
                    TripSchemaV1.Destination(
                        name: "Paris",
                        places: [TripSchemaV1.Place(
                            name: "Museum",
                            latitude: 48.86,
                            longtitude: 2.34,
                            category: .museum,
                        )],
                        country: "France",
                        arrivalDate: start.addingTimeInterval(86400),
                        departureDate: start.addingTimeInterval(172_800),
                        coverAssetName: "Image 1",
                    ),
                    TripSchemaV1.Destination(
                        name: "Rome",
                        country: "Italy",
                        arrivalDate: start,
                        departureDate: start.addingTimeInterval(86400),
                    ),
                    TripSchemaV1.Destination(name: "Undated"),
                ],
                startDate: start,
                endDate: start.addingTimeInterval(259_200),
                travelersCount: 3,
                coverAssetName: "Image 2",
                coverPhotoData: Data(repeating: 65, count: 1_100_000),
                budgetAmount: 1234.5,
                budgetCurrencyCode: "EUR",
                notes: [TripSchemaV1.Note(text: "Keep this note")],
            ))
            context.insert(TripSchemaV1.Trip(
                name: "Other trip",
                tripDescription: nil,
                startDate: start,
                endDate: start,
                travelersCount: 1,
            ))
            try context.save()
        }
    }
}
