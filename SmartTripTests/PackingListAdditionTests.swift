@testable import SmartTrip
import SwiftData
import XCTest

@MainActor
final class PackingListAdditionTests: XCTestCase {
    private func repository() throws -> SwiftDataTripRepository {
        try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
    }

    func testAtomicAppendSkipsNormalizedDuplicatesAndPreservesExistingStateAndSharedScope() throws {
        let repository = try repository()
        let a = DestinationPlan(name: "Kyiv"), b = DestinationPlan(name: "Lviv")
        let trip = TripPlan(name: "Trip", destinations: [a, b])
        try repository.save(trip)
        var list = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.type == .packing })
        let old = ChecklistItem(
            name: "USB-C cable",
            category: "Electronics",
            quantity: 3,
            note: "Keep note",
            isCompleted: true,
        )
        list.items = [old]
        try repository.saveChecklist(list, tripID: trip.id)
        let shared = ChecklistItem(
            name: "Jacket",
            quantity: 1,
            isCompleted: true,
            isGeneral: false,
            destinationIDs: [a.id, b.id],
        )
        let general = ChecklistItem(name: "Socks", quantity: 2)
        let result = try repository.appendPackingItems([
            ChecklistItem(name: " usb c CABLE "), shared, general, ChecklistItem(name: "ＳＯＣＫＳ"),
        ], tripID: trip.id, checklistID: list.id, createIfMissing: false)
        XCTAssertEqual(result.addedCount, 2)
        XCTAssertEqual(result.skippedCount, 2)
        let saved = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id })
        XCTAssertEqual(saved.items.count, 3)
        XCTAssertEqual(saved.items[0], old)
        XCTAssertEqual(saved.items[1].destinationIDs, [a.id, b.id])
        XCTAssertFalse(saved.items[1].isCompleted)
        XCTAssertFalse(saved.items[1].isGeneral)
        XCTAssertTrue(saved.items[2].isGeneral)
        XCTAssertTrue(saved.items[2].destinationIDs.isEmpty)
        let repeatResult = try repository.appendPackingItems(
            [shared, general],
            tripID: trip.id,
            checklistID: list.id,
            createIfMissing: false,
        )
        XCTAssertEqual(repeatResult.addedCount, 0)
        XCTAssertEqual(repeatResult.skippedCount, 2)
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id }, saved)
    }

    func testStaleDestinationRejectsWholeBatchAndMissingListRequiresConfirmation() throws {
        let repository = try repository()
        let trip = TripPlan(name: "Trip")
        try repository.save(trip)
        let list = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.type == .packing })
        let bad = ChecklistItem(name: "Jacket", isGeneral: false, destinationIDs: [UUID()])
        XCTAssertThrowsError(try repository.appendPackingItems(
            [ChecklistItem(name: "Socks"), bad],
            tripID: trip.id,
            checklistID: nil,
            createIfMissing: false,
        )) { error in
            guard case let PackingListAdditionError.invalidDestinations(ids) = error
            else {
                return XCTFail("Expected invalid destinations")
            }
            XCTAssertEqual(ids, [bad.id])
        }
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id }?.items.count, 0)
        // Simulate a legacy store where the packing list was previously deleted.
        let context = ModelContext(repository.container)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<ChecklistRecord>()).first { $0.stableID == list.id })
        context.delete(record)
        try context.save()
        XCTAssertThrowsError(try repository.appendPackingItems(
            [ChecklistItem(name: "Socks")],
            tripID: trip.id,
            checklistID: list.id,
            createIfMissing: false,
        )) { error in
            guard case PackingListAdditionError.packingListMissing = error
            else {
                return XCTFail("Expected confirmation")
            }
        }
        XCTAssertFalse(try XCTUnwrap(repository.fetchTrip(id: trip.id)).checklists.contains { $0.type == .packing })
        let result = try repository.appendPackingItems(
            [ChecklistItem(name: "Socks")],
            tripID: trip.id,
            checklistID: list.id,
            createIfMissing: true,
        )
        let current = try XCTUnwrap(repository.fetchTrip(id: trip.id))
        XCTAssertEqual(current.checklists.filter { $0.type == .packing }.count, 1)
        XCTAssertEqual(current.checklists.first { $0.type == .packing }?.id, result.checklistID)
        XCTAssertEqual(result.addedCount, 1)
    }

    func testPreviewSurvivesSaveFailureAndAllowsRepairOrExclusionWithoutRegeneration() async throws {
        let storage = try repository()
        let stop = DestinationPlan(name: "Kyiv")
        var trip = TripPlan(name: "Trip", destinations: [stop])
        try storage.save(trip)
        let repository = FailingAppendRepository(storage)
        let shared = ChecklistItem(name: "Jacket", isGeneral: false, destinationIDs: [stop.id])
        let general = ChecklistItem(name: "Socks")
        let service = DraftService(Checklist(name: "Draft", type: .packing, items: [shared, general]))
        let model = PackingListGenerationViewModel(trip: trip, service: service, repository: repository)
        model.generate(language: "en", calendar: .current)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while model.state == .loading, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(model.state, .success)
        let selected = model.selectedItemIDs
        repository.failAppend = true
        model.addSelectedItems()
        XCTAssertNotNil(model.saveError)
        XCTAssertNil(model.saveResult)
        XCTAssertEqual(model.selectedItemIDs, selected)
        XCTAssertEqual(model.draft?.items, [shared, general])
        repository.failAppend = false
        trip.destinations = []
        try storage.save(trip)
        model.addSelectedItems()
        XCTAssertEqual(model.invalidDestinationItemIDs, [shared.id])
        XCTAssertFalse(model.canAddSelectedItems)
        var repaired = shared
        repaired.isGeneral = true
        repaired.destinationIDs = []
        try model.updateDraftItem(repaired)
        XCTAssertTrue(model.canAddSelectedItems)
        model.toggleItem(general.id)
        model.addSelectedItems()
        let result = try XCTUnwrap(model.saveResult)
        XCTAssertEqual(result.addedCount, 1)
        let saved = try XCTUnwrap(storage.fetchTrip(id: trip.id)?.checklists.first { $0.id == result.checklistID })
        XCTAssertEqual(saved.items.map(\.name), ["Jacket"])
        XCTAssertTrue(saved.items[0].isGeneral)
        XCTAssertFalse(saved.items[0].isCompleted)
        model.addSelectedItems()
        XCTAssertEqual(repository.successfulAppends, 1)
        XCTAssertEqual(service.calls, 1)
    }

    func testPreviewRequiresExplicitConfirmationBeforeCreatingMissingList() async throws {
        let repository = try repository()
        let trip = TripPlan(name: "Trip")
        try repository.save(trip)
        let list = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.type == .packing })
        // Simulate a legacy store where the packing list was previously deleted.
        let context = ModelContext(repository.container)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<ChecklistRecord>()).first { $0.stableID == list.id })
        context.delete(record)
        try context.save()
        let service = DraftService(Checklist(name: "Draft", type: .packing, items: [ChecklistItem(name: "Socks")]))
        let model = PackingListGenerationViewModel(trip: trip, service: service, repository: repository)
        model.generate(language: "en", calendar: .current)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while model.state == .loading, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        model.addSelectedItems()
        XCTAssertTrue(model.needsCreationConfirmation)
        XCTAssertNil(model.saveResult)
        XCTAssertEqual(model.selectedItemIDs.count, 1)
        XCTAssertFalse(try XCTUnwrap(repository.fetchTrip(id: trip.id)).checklists.contains { $0.type == .packing })
        model.needsCreationConfirmation = false
        model.addSelectedItems(createIfMissing: true)
        XCTAssertEqual(model.saveResult?.addedCount, 1)
        XCTAssertEqual(service.calls, 1)
    }

    private final class DraftService: PackingListGenerationService {
        let draft: Checklist
        var calls = 0
        init(_ draft: Checklist) { self.draft = draft }
        func generate(
            for _: TripPlan,
            scope _: PackingListScope,
            plannedActivities _: [UUID: [String]],
            language _: String,
            activities _: [PackingActivity],
            calendar _: Calendar,
        ) async throws -> Checklist { calls += 1; return draft }
    }

    private final class FailingAppendRepository: TripRepository {
        let base: any TripRepository
        var failAppend = false
        var successfulAppends = 0
        init(_ base: any TripRepository) { self.base = base }
        func appendPackingItems(
            _ items: [ChecklistItem],
            tripID: UUID,
            checklistID: UUID?,
            createIfMissing: Bool,
        ) throws -> PackingListAdditionResult {
            if failAppend {
                throw CocoaError(.fileWriteNoPermission)
            }
            let result = try base.appendPackingItems(
                items,
                tripID: tripID,
                checklistID: checklistID,
                createIfMissing: createIfMissing,
            )
            successfulAppends += 1
            return result
        }

        func fetchTrips() throws -> [TripPlan] { try base.fetchTrips() }
        func fetchTrip(id: UUID) throws -> TripPlan? { try base.fetchTrip(id: id) }
        func save(_ trip: TripPlan) throws { try base.save(trip) }
        func deleteTrip(id: UUID) throws { try base.deleteTrip(id: id) }
        func saveChecklist(_ checklist: Checklist, tripID: UUID) throws { try base.saveChecklist(
            checklist,
            tripID: tripID,
        ) }
        func deleteChecklist(id: UUID, tripID: UUID) throws { try base.deleteChecklist(id: id, tripID: tripID) }
    }
}
