@testable import SmartTrip
import SwiftData
import XCTest

@MainActor
final class ChecklistTests: XCTestCase {
    func testGeneratedAssociationsSurviveEditingAndReopeningAndCascadeOnDeletion() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "checklist.store")
        let first = DestinationPlan(name: "Vienna")
        let second = DestinationPlan(name: "Prague")
        let trip = TripPlan(name: "Trip", destinations: [first, second])
        let shared = ChecklistItem(name: "Coat", category: "Clothing", isGeneral: false,
                                   destinationIDs: [first.id, second.id])
        let exclusive = ChecklistItem(name: "City pass", isGeneral: false, destinationIDs: [first.id])
        let general = ChecklistItem(name: "Passport")
        var checklistID: UUID?
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            try repository.save(trip)
            checklistID = try repository.appendPackingItems(
                [shared, exclusive, general], tripID: trip.id, checklistID: nil, createIfMissing: true,
            ).checklistID
            let editor = TripEditorViewModel(trip: trip, onSave: repository.save)
            editor.draft.name = "Edited trip"
            editor.moveDestination(id: second.id, by: -1)
            editor.draft.destinations[0].name = "Renamed Prague"
            XCTAssertTrue(editor.save(), editor.errorMessage ?? "")
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            var reopened = try XCTUnwrap(repository.fetchTrip(id: trip.id))
            let list = try XCTUnwrap(reopened.checklists.first { $0.id == checklistID })
            XCTAssertEqual(list.items.map(\.name), [shared.name, exclusive.name, general.name])
            XCTAssertEqual(list.items[0].destinationIDs, [first.id, second.id])
            XCTAssertEqual(list.items[1].destinationIDs, [first.id])
            reopened.destinations.removeAll { $0.id == first.id }
            try repository.save(reopened)
        }
        try autoreleasepool {
            let container = try TripPersistence.makeContainer(url: url)
            let repository = SwiftDataTripRepository(container: container)
            var reopened = try XCTUnwrap(repository.fetchTrip(id: trip.id))
            let list = try XCTUnwrap(reopened.checklists.first { $0.id == checklistID })
            XCTAssertEqual(list.items.map(\.name), [shared.name, general.name])
            XCTAssertEqual(list.items[0].destinationIDs, [second.id])
            XCTAssertFalse(list.items[0].isGeneral)
            XCTAssertTrue(list.items[1].isGeneral)
            XCTAssertTrue(list.items[1].destinationIDs.isEmpty)
            reopened.destinations = []
            try repository.save(reopened)
            XCTAssertEqual(
                try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == checklistID }?.items.map(\.name),
                [general.name],
            )
            XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<ChecklistItemRecord>()), 6)
        }
    }

    func testPackingListSurvivesClearingAndReopeningWhileOtherDefaultsCanBeDeleted() throws {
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
            XCTAssertEqual(defaults.map(\.name), ["Packing list", "Before departure", "Documents"].map { L10n.text($0) })
            XCTAssertEqual(defaults.map(\.type), [.packing, .preparation, .documents])
            XCTAssertTrue(defaults.filter { $0.type != .documents }.allSatisfy(\.items.isEmpty))
            XCTAssertEqual(
                defaults.first { $0.type == .documents }?.items.map(\.name),
                ["ID card", "Passport", "Tickets", "Booking confirmations", "Travel insurance"].map { L10n.text($0) },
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
            try repository.saveChecklist(renamed, tripID: trip.id)
            XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first, renamed)
            for checklist in defaults {
                try repository.deleteChecklist(id: checklist.id, tripID: trip.id)
            }
            try repository.save(editedTrip)
            let retained = try XCTUnwrap(repository.fetchTrip(id: trip.id)).checklists
            XCTAssertEqual(retained.map(\.id), [renamed.id])
            XCTAssertTrue(try XCTUnwrap(retained.first).items.isEmpty)
            var changedType = renamed
            changedType.type = .custom
            XCTAssertThrowsError(try repository.saveChecklist(changedType, tripID: trip.id))

            let invalidTrip = TripPlan(name: "Failed trip", destinations: editedTrip.destinations)
            XCTAssertThrowsError(try repository.save(invalidTrip))
            XCTAssertNil(try repository.fetchTrip(id: invalidTrip.id))
            XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<ChecklistRecord>()), 1)
        }
        try autoreleasepool {
            let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(url: url))
            var reopened = try XCTUnwrap(repository.fetchTrip(id: trip.id))
            XCTAssertEqual(reopened.checklists.map(\.id), [originalIDs[0]])
            XCTAssertTrue(try XCTUnwrap(reopened.checklists.first).items.isEmpty)
            reopened.tripDescription = "Saved after reopening"
            try repository.save(reopened)
            XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.map(\.id), [originalIDs[0]])
            let another = TripPlan(name: "Another trip")
            try repository.save(another)
            let defaults = try XCTUnwrap(repository.fetchTrip(id: another.id)).checklists
            XCTAssertEqual(defaults.count, 3)
            XCTAssertTrue(Set(defaults.map(\.id)).isDisjoint(with: originalIDs))
        }
    }

    func testDeletedDestinationRemovesExclusiveItemsAndRetainsSharedAndGeneralItems() throws {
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
        XCTAssertNil(saved.items.first { $0.id == specific.id })
        XCTAssertEqual(saved.items.first { $0.id == shared.id }?.destinationIDs, [b.id])
        XCTAssertEqual(saved.visibleItems(.general).map(\.id), [general.id])
        XCTAssertEqual(saved.visibleItems(.destination(b.id)).map(\.id), [shared.id])
        XCTAssertEqual(saved.items.count, 2)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<ChecklistItemRecord>()), 7)
        oldDraft.destinations = []
        try repository.save(oldDraft)
        XCTAssertEqual(
            try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == checklist.id }?.items,
            [general],
        )
        try repository.deleteTrip(id: trip.id)
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ChecklistRecord>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ChecklistItemRecord>()), 0)
    }

    func testCategoryToggleRespectsFilterAndPackingClearPreservesList() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let a = DestinationPlan(name: "A"), b = DestinationPlan(name: "B")
        let trip = TripPlan(name: "Trip", destinations: [a, b])
        try repository.save(trip)
        var list = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.type == .packing })
        list.items = [
            ChecklistItem(name: "Coat", category: "Clothing", isGeneral: false, destinationIDs: [a.id, b.id]),
            ChecklistItem(name: "Shirt", category: "Clothing", isCompleted: true, isGeneral: false, destinationIDs: [a.id]),
            ChecklistItem(name: "Hat", category: "Clothing", isGeneral: false, destinationIDs: [b.id]),
            ChecklistItem(name: "Charger", category: "Electronics"),
        ]
        try repository.saveChecklist(list, tripID: trip.id)
        let model = ChecklistsViewModel(tripID: trip.id, repository: repository, onChange: {})
        model.load()
        model.toggleCategory("Clothing", checklistID: list.id, filter: .destination(a.id))
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id }?.items.map(\.isCompleted),
                       [true, true, false, false])
        model.toggleCategory("Clothing", checklistID: list.id, filter: .destination(a.id))
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id }?.items.map(\.isCompleted),
                       [false, false, false, false])
        model.toggleCategory("Clothing", checklistID: list.id, filter: .all)
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id }?.items.map(\.isCompleted),
                       [true, true, true, false])
        XCTAssertTrue(model.delete(list))
        let cleared = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id })
        XCTAssertEqual(cleared.name, list.name)
        XCTAssertEqual(cleared.type, .packing)
        XCTAssertTrue(cleared.items.isEmpty)
        XCTAssertNotNil(model.trip?.checklists.first { $0.id == list.id })
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<ChecklistItemRecord>()), 5)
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
