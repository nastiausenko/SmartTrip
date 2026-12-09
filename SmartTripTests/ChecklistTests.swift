@testable import SmartTrip
import SwiftData
import XCTest

@MainActor
final class ChecklistTests: XCTestCase {
    func testNewTripDefaultsArePersistentEditableAndNeverRecreated() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "default.store")
        let trip = TripPlan(name: "New trip")
        var originalIDs: [UUID] = []
        try autoreleasepool {
            let container = try TripPersistence.makeContainer(url: url)
            let repository = SwiftDataTripRepository(container: container)
            try repository.save(trip)
            let defaults = try XCTUnwrap(repository.fetchTrip(id: trip.id)).checklists
            XCTAssertEqual(defaults.map(\.name), ["Packing list", "Before departure", "Documents"])
            XCTAssertEqual(defaults.map(\.type), [.packing, .preparation, .documents])
            XCTAssertTrue(defaults.filter { $0.type != .documents }.allSatisfy(\.items.isEmpty))
            XCTAssertEqual(
                defaults.first { $0.type == .documents }?.items.map(\.name),
                ["ID card", "Passport", "Tickets", "Booking confirmations", "Travel insurance"],
            )
            var documents = try XCTUnwrap(defaults.first { $0.type == .documents })
            documents.items.removeAll()
            try repository.saveChecklist(documents, tripID: trip.id)
            originalIDs = defaults.map(\.id)
            var editedTrip = trip
            editedTrip.name = "Edited trip"
            editedTrip.destinations = [DestinationPlan(name: "City")]
            try repository.save(editedTrip)
            XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.map(\.id), originalIDs)
            XCTAssertTrue(
                try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.type == .documents })
                    .items.isEmpty,
            )

            var renamed = defaults[0]
            renamed.name = "My luggage"
            renamed.type = .custom
            try repository.saveChecklist(renamed, tripID: trip.id)
            XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first, renamed)
            for checklist in defaults {
                try repository.deleteChecklist(id: checklist.id, tripID: trip.id)
            }
            try repository.save(editedTrip)
            XCTAssertTrue(try XCTUnwrap(repository.fetchTrip(id: trip.id)).checklists.isEmpty)

            let invalidTrip = TripPlan(name: "Failed trip", destinations: editedTrip.destinations)
            XCTAssertThrowsError(try repository.save(invalidTrip))
            XCTAssertNil(try repository.fetchTrip(id: invalidTrip.id))
            XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<ChecklistRecord>()), 0)
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            var reopened = try XCTUnwrap(repository.fetchTrip(id: trip.id))
            XCTAssertTrue(reopened.checklists.isEmpty)
            reopened.tripDescription = "Saved after reopening"
            try repository.save(reopened)
            XCTAssertTrue(try XCTUnwrap(repository.fetchTrip(id: trip.id)).checklists.isEmpty)
            let another = TripPlan(name: "Another trip")
            try repository.save(another)
            let defaults = try XCTUnwrap(repository.fetchTrip(id: another.id)).checklists
            XCTAssertEqual(defaults.count, 3)
            XCTAssertTrue(Set(defaults.map(\.id)).isDisjoint(with: originalIDs))
        }
    }

    func testSharedItemsStayConsistentAndDeletedDestinationDoesNotMakeThemGeneral() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let a = DestinationPlan(name: "A"), b = DestinationPlan(name: "B")
        let trip = TripPlan(name: "Trip", destinations: [a, b])
        try repository.save(trip)
        let general = ChecklistItem(name: "General")
        let shared = ChecklistItem(name: "Shared", quantity: 1, isGeneral: false, destinationIDs: [a.id, b.id])
        let specific = ChecklistItem(name: "Specific", isGeneral: false, destinationIDs: [a.id])
        let checklist = Checklist(name: "Packing", type: .packing, items: [general, shared, specific])
        try repository.saveChecklist(checklist, tripID: trip.id)
        let model = ChecklistsViewModel(tripID: trip.id, repository: repository, onChange: {})
        model.load()
        XCTAssertEqual(model.trip?.checklists.first(where: { $0.id == checklist.id })?.visibleItems(.all).count, 3)
        XCTAssertEqual(
            model.trip?.checklists.first(where: { $0.id == checklist.id })?.visibleItems(.general).map(\.id),
            [general.id],
        )
        XCTAssertEqual(
            model.trip?.checklists.first(where: { $0.id == checklist.id })?.visibleItems(.destination(a.id)).count,
            2,
        )
        model
            .changeItem(shared, checklistID: checklist.id) {
                $0.isCompleted.toggle(); $0.quantity = ($0.quantity ?? 0) + 1
            }
        model
            .changeItem(shared, checklistID: checklist.id) {
                $0.isCompleted.toggle(); $0.quantity = ($0.quantity ?? 0) + 1
            }
        model.moveItem(id: shared.id, by: 1, checklistID: checklist.id, filter: .destination(a.id))
        var saved = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first(where: { $0.id == checklist.id }))
        XCTAssertEqual(saved.items.map(\.id), [general.id, specific.id, shared.id])
        XCTAssertEqual(saved.items.last?.quantity, 3)
        XCTAssertEqual(saved.items.last?.isCompleted, false)
        var oldDraft = trip
        oldDraft.destinations = [b]
        try repository.save(oldDraft)
        saved = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first(where: { $0.id == checklist.id }))
        let detached = try XCTUnwrap(saved.items.first { $0.id == specific.id })
        XCTAssertFalse(detached.isGeneral)
        XCTAssertTrue(detached.destinationIDs.isEmpty)
        XCTAssertEqual(saved.visibleItems(.general).map(\.id), [general.id])
        XCTAssertEqual(saved.visibleItems(.destination(b.id)).map(\.id), [shared.id])
        XCTAssertEqual(saved.items.count, 3)
        try repository.deleteTrip(id: trip.id)
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ChecklistRecord>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ChecklistItemRecord>()), 0)
    }

    func testInvalidOrForeignChecklistItemsDoNotOverwriteSavedData() throws {
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        let trip = TripPlan(name: "Trip")
        try repository.save(trip)
        let item = ChecklistItem(name: "Item")
        let checklist = Checklist(name: "Documents", type: .documents, items: [item])
        try repository.saveChecklist(checklist, tripID: trip.id)
        var invalid = checklist
        invalid.items[0].isGeneral = false
        invalid.items[0].destinationIDs = [UUID()]
        XCTAssertThrowsError(try repository.saveChecklist(invalid, tripID: trip.id))
        XCTAssertThrowsError(try repository.saveChecklist(Checklist(name: "Other", items: [item]), tripID: trip.id))
        XCTAssertEqual(
            try repository.fetchTrip(id: trip.id)?.checklists.first(where: { $0.id == checklist.id }),
            checklist,
        )
    }

    func testVersionTwoStoreMigratesAndChecklistsSurviveReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "default.store")
        let tripID = UUID()
        try autoreleasepool {
            let schema = Schema(versionedSchema: TripSchemaV2.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: url)],
            )
            let context = ModelContext(container)
            context.insert(TripRecord(id: tripID, name: "Legacy", tripDescription: "Keep me", travelersCount: 2))
            try context.save()
        }
        let checklist = Checklist(
            name: "Packing",
            type: .packing,
            items: [ChecklistItem(name: "Coat", quantity: 2, note: "Warm")],
        )
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            XCTAssertEqual(try repository.fetchTrip(id: tripID)?.tripDescription, "Keep me")
            var legacy = try XCTUnwrap(repository.fetchTrip(id: tripID))
            XCTAssertTrue(legacy.checklists.isEmpty)
            legacy.name = "Edited legacy"
            try repository.save(legacy)
            XCTAssertTrue(try XCTUnwrap(repository.fetchTrip(id: tripID)).checklists.isEmpty)
            try repository.saveChecklist(checklist, tripID: tripID)
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            XCTAssertEqual(try repository.fetchTrip(id: tripID)?.checklists, [checklist])
            XCTAssertEqual(try repository.fetchTrip(id: tripID)?.name, "Edited legacy")
        }
    }
}
