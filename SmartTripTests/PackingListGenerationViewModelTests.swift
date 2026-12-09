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
        var activities: [PackingActivity] = []
        var pending: [CheckedContinuation<Checklist, Error>] = []
        func generate(
            for _: TripPlan,
            language: String,
            activities: [PackingActivity],
            calendar _: Calendar,
        ) async throws -> Checklist {
            calls += 1
            self.language = language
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
