@testable import SmartTrip
import XCTest

@MainActor
final class PackingListGenerationViewModelTests: XCTestCase {
    private let trip = TripPlan(name: "Trip", destinations: [DestinationPlan(name: "Kyiv", country: "Ukraine")])

    func testSuccessBlocksDoubleSubmissionAndSelectionDoesNotRegenerateOrCompleteItems() async {
        let service = ControlledService()
        let model = PackingListGenerationViewModel(trip: trip, service: service)
        model.activities = [.walking, .hiking]
        model.generate(language: "uk", calendar: .current)
        model.generate(language: "uk", calendar: .current)
        XCTAssertEqual(model.state, .loading)
        await eventually { service.pending.count == 1 }
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(service.language, "uk")
        XCTAssertEqual(Set(service.activities), [.walking, .hiking])
        let draft = Checklist(name: "Packing list", type: .packing, items: [
            ChecklistItem(name: "Shirt", category: "Clothing", quantity: 2),
            ChecklistItem(name: "Cable", category: "Electronics"),
        ])
        service.pending.removeFirst().resume(returning: draft)
        await eventually { model.state == .success }
        XCTAssertEqual(model.selectedItemIDs, Set(draft.items.map(\.id)))
        model.toggleItem(draft.items[0].id)
        XCTAssertEqual(model.selectedItemIDs.count, 1)
        model.deselectAll()
        XCTAssertTrue(model.selectedItemIDs.isEmpty)
        model.selectAll()
        model.activities.insert(.swimming)
        model.cancel() // Dismissing/reopening a completed flow must retain its local draft.
        XCTAssertEqual(model.draft?.id, draft.id)
        XCTAssertEqual(model.state, .success)
        XCTAssertTrue(model.draft?.items.allSatisfy { !$0.isCompleted } == true)
        XCTAssertTrue(trip.checklists.isEmpty)
        XCTAssertEqual(service.calls, 1)
    }

    func testCancellationAndLateResponseCannotOverwriteANewRequest() async {
        let service = ControlledService()
        let model = PackingListGenerationViewModel(trip: trip, service: service)
        model.generate(language: "en", calendar: .current)
        await eventually { service.pending.count == 1 }
        model.cancel()
        XCTAssertEqual(model.state, .idle)
        model.generate(language: "en", calendar: .current)
        await eventually { service.pending.count == 2 }
        service.pending.removeFirst().resume(returning: Checklist(name: "Late draft", type: .packing))
        let current = Checklist(name: "Current draft", type: .packing, items: [ChecklistItem(name: "Shirt")])
        service.pending.removeFirst().resume(returning: current)
        await eventually { model.state == .success }
        XCTAssertEqual(model.draft?.id, current.id)
        XCTAssertEqual(service.calls, 2)
    }

    func testFailureRequiresManualRetryAndKeepsAnExistingDraft() async {
        let service = ControlledService()
        let model = PackingListGenerationViewModel(trip: trip, service: service)
        model.generate(language: "en", calendar: .current)
        await eventually { service.pending.count == 1 }
        let draft = Checklist(name: "Draft", type: .packing, items: [ChecklistItem(name: "Shirt")])
        service.pending.removeFirst().resume(returning: draft)
        await eventually { model.state == .success }
        model.deselectAll()
        model.generate(language: "en", calendar: .current)
        await eventually { service.pending.count == 1 }
        service.pending.removeFirst().resume(throwing: PackingListGenerationError.rateLimited(retryAfter: "10"))
        await eventually {
            if case .failure = model.state {
                return true
            }; return false
        }
        XCTAssertEqual(service.calls, 2)
        XCTAssertEqual(model.draft?.id, draft.id)
        XCTAssertTrue(model.selectedItemIDs.isEmpty)
        model.generate(language: "en", calendar: .current)
        await eventually { service.pending.count == 1 }
        let replacement = Checklist(name: "New draft", type: .packing, items: [ChecklistItem(name: "Socks")])
        service.pending.removeFirst().resume(returning: replacement)
        await eventually { model.state == .success }
        XCTAssertEqual(service.calls, 3)
        XCTAssertEqual(model.selectedItemIDs, Set(replacement.items.map(\.id)))
    }

    func testCancellingRequestActuallyCancelsServiceTask() async {
        let started = expectation(description: "Generation started")
        let cancelled = expectation(description: "Generation cancelled")
        let model = PackingListGenerationViewModel(
            trip: trip,
            service: CancellableService(started: started, cancelled: cancelled),
        )
        model.generate(language: "en", calendar: .current)
        await fulfillment(of: [started], timeout: 2)
        model.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertEqual(model.state, .idle)
        XCTAssertNil(model.draft)
    }

    func testRegenerationReadsFreshPackingItemsAndScopedActivitiesAndPreservesSavedItems() async throws {
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        let a = DestinationPlan(name: "Kyiv"), b = DestinationPlan(name: "Lviv")
        let trip = TripPlan(name: "Trip", destinations: [a, b])
        try repository.save(trip)
        try repository.saveItineraryDay(ItineraryDay(destinationID: a.id, date: "2026-12-10", timeZoneID: "UTC",
                                                     items: [ItineraryItem(title: "Kyiv activity")]), tripID: trip.id)
        try repository.saveItineraryDay(ItineraryDay(destinationID: b.id, date: "2026-12-11", timeZoneID: "UTC",
                                                     items: [ItineraryItem(title: "Lviv activity")]), tripID: trip.id)
        let service = ControlledService()
        let model = PackingListGenerationViewModel(trip: trip, service: service, repository: repository,
                                                   scope: .destination(b.id), itineraryRepository: repository)
        let savedItem = ChecklistItem(name: "USB-C cable", category: "Electronics", quantity: 2,
                                      note: "Keep", isCompleted: true)
        var list = try XCTUnwrap(repository.fetchTrip(id: trip.id)?.checklists.first { $0.type == .packing })
        list.items = [savedItem]
        try repository.saveChecklist(list, tripID: trip.id)
        model.generate(language: "uk", calendar: .current)
        await eventually { service.pending.count == 1 }
        XCTAssertEqual(service.scope, .destination(b.id))
        XCTAssertEqual(service.planned, [b.id: ["Lviv activity"]])
        XCTAssertEqual(service.receivedTrip?.checklists.first { $0.id == list.id }?.items, [savedItem])
        service.pending.removeFirst().resume(returning: Checklist(name: "Draft", type: .packing, items: [
            ChecklistItem(name: "usb c CABLE"), ChecklistItem(name: "Rain coat", isGeneral: false, destinationIDs: [b.id]),
        ]))
        await eventually { model.state == .success }
        XCTAssertEqual(model.draft?.items.map(\.name), ["Rain coat"])
        // Another edit happens after generation but before confirmation.
        let intervening = ChecklistItem(name: "Rain coat", quantity: 3, isCompleted: true,
                                       isGeneral: false, destinationIDs: [b.id])
        list.items.append(intervening)
        try repository.saveChecklist(list, tripID: trip.id)
        model.addSelectedItems()
        XCTAssertEqual(model.saveResult?.addedCount, 0)
        XCTAssertEqual(model.saveResult?.skippedCount, 1)
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.checklists.first { $0.id == list.id }?.items,
                       [savedItem, intervening])
        model.generate(language: "uk", calendar: .current)
        await eventually { service.pending.count == 1 }
        XCTAssertEqual(service.receivedTrip?.checklists.first { $0.id == list.id }?.items, [savedItem, intervening])
        service.pending.removeFirst().resume(returning: Checklist(name: "Draft", type: .packing, items: [intervening]))
        await eventually { model.state == .success }
        XCTAssertTrue(model.draft?.items.isEmpty == true)
        XCTAssertFalse(model.canAddSelectedItems)
    }

    private func eventually(_ predicate: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while !predicate(), clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(predicate())
    }

    private final class ControlledService: PackingListGenerationService {
        var calls = 0
        var language: String?
        var scope: PackingListScope?
        var planned: [UUID: [String]] = [:]
        var receivedTrip: TripPlan?
        var activities: [PackingActivity] = []
        var pending: [CheckedContinuation<Checklist, Error>] = []
        func generate(
            for trip: TripPlan,
            scope: PackingListScope,
            plannedActivities: [UUID: [String]],
            language: String,
            activities: [PackingActivity],
            calendar _: Calendar,
        ) async throws -> Checklist {
            calls += 1
            self.language = language
            self.scope = scope
            planned = plannedActivities
            receivedTrip = trip
            self.activities = activities
            // Deliberately non-cooperative to verify that stale responses are ignored after cancellation.
            return try await withCheckedThrowingContinuation { pending.append($0) }
        }
    }

    private final class CancellableService: PackingListGenerationService {
        let started: XCTestExpectation
        let cancelled: XCTestExpectation
        init(started: XCTestExpectation, cancelled: XCTestExpectation) {
            self.started = started; self.cancelled = cancelled
        }

        func generate(
            for _: TripPlan,
            scope _: PackingListScope,
            plannedActivities _: [UUID: [String]],
            language _: String,
            activities _: [PackingActivity],
            calendar _: Calendar,
        ) async throws -> Checklist {
            started.fulfill()
            do { try await Task.sleep(for: .seconds(30)) }
            catch { cancelled.fulfill(); throw error }
            return Checklist(name: "Unreachable")
        }
    }
}
