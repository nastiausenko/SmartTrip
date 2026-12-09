@testable import SmartTrip
import SwiftData
import XCTest

@MainActor final class ItineraryOptimizationViewModelTests: XCTestCase {
    private func fixture() throws -> (SwiftDataTripRepository, ItineraryProposal) {
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-10T12:00:00Z"))
        let destination = DestinationPlan(name: "Paris", arrivalDate: date, departureDate: date)
        let trip = TripPlan(name: "Trip", destinations: [destination]); try repository.save(trip)
        try repository.savePlace(
            SavedPlace(destinationID: destination.id, name: "Museum", coordinate: GeographicCoordinate(
                latitude: 48,
                longitude: 2,
            ), category: .museum),
            tripID: trip.id,
        )
        let input = try repository.itineraryGenerationInput(
            tripID: trip.id,
            destinationID: destination.id,
            timeZoneID: "UTC",
        )
        let settings = ItineraryGenerationSettings(
            scope: .selectedDay,
            selectedDate: "2026-12-10",
            language: "uk",
            options: .init(),
        )
        let prepared = try ItineraryContextBuilder().prepare(input, settings: settings)
        let response = Data(
            #"{"days":[{"date":"2026-12-10","activities":[{"activityRef":null,"placeRef":"p1","order":0,"recommendedStartMinute":600,"recommendedDurationMinutes":60}]}],"omittedActivityRefs":[],"warnings":[]}"#
                .utf8,
        )
        return try (repository, ItineraryProposalValidator().proposal(data: response, context: prepared))
    }

    private func model(
        _ repository: SwiftDataTripRepository,
        _ proposal: ItineraryProposal,
        _ service: any ItineraryGenerationService,
    ) -> ItineraryOptimizationViewModel {
        ItineraryOptimizationViewModel(
            tripID: proposal.input.tripID,
            destinationID: proposal.input.destination.id,
            timeZoneID: "UTC",
            selectedDate: "2026-12-10",
            scope: .selectedDay,
            service: service,
            repository: repository,
        )
    }

    private func wait(_ model: ItineraryOptimizationViewModel) async {
        for _ in 0 ..< 1000 {
            if model.state != .loading {
                return
            }; await Task.yield()
        }
        XCTFail("Generation did not finish")
    }

    func testEmptyPlanGeneratesPreviewWithoutSavingAndAppliesOnlyOnce() async throws {
        let (repo, proposal) = try fixture()
        let service = OptimizationStub(proposal: proposal)
        let vm = model(repo, proposal, service)
        XCTAssertFalse(vm.canApply)
        vm.generate(language: "uk"); await wait(vm)
        XCTAssertEqual(vm.state, .preview); XCTAssertTrue(vm.canApply)
        XCTAssertTrue(
            try repo
                .itineraryDays(tripID: proposal.input.tripID, destinationID: proposal.input.destination.id).isEmpty,
        )
        XCTAssertEqual(try vm.badges(for: XCTUnwrap(vm.proposal?.days.first?.items.first?.id)), ["Added"])
        XCTAssertTrue(vm.apply()); XCTAssertFalse(vm.apply())
        XCTAssertEqual(
            try repo.itineraryDays(tripID: proposal.input.tripID, destinationID: proposal.input.destination.id).first?
                .items.count,
            1,
        )
    }

    func testFailureRequiresManualRetryAndForwardsScopeAndOptions() async throws {
        let (repo, proposal) = try fixture()
        let service = OptimizationStub(proposal: proposal); service.failFirst = true
        let vm = model(repo, proposal, service)
        vm.scope = .entireStay; vm.options.weatherConditions = false
        vm.generate(language: "en-US"); await wait(vm)
        XCTAssertEqual(vm.state, .failed); XCTAssertNotNil(vm.errorMessage); XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(service.lastSettings?.scope, .entireStay)
        XCTAssertNil(service.lastSettings?.selectedDate)
        XCTAssertEqual(service.lastSettings?.options.weatherConditions, false)
        vm.generate(language: "en-US"); await wait(vm)
        XCTAssertEqual(service.calls, 2); XCTAssertEqual(vm.state, .preview)
    }

    func testCancellationIgnoresLateNoncooperativeResultAndAllowsNewRequest() async throws {
        let (repo, proposal) = try fixture()
        let service = OptimizationStub(proposal: proposal); service.hold = true
        let vm = model(repo, proposal, service)
        vm.generate(language: "uk"); vm.generate(language: "uk")
        while service.continuation == nil {
            await Task.yield()
        }
        XCTAssertEqual(service.calls, 1)
        vm.cancel(); service.continuation?.resume(returning: proposal)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        XCTAssertEqual(vm.state, .idle); XCTAssertNil(vm.proposal); XCTAssertFalse(vm.canApply)
        service.hold = false; vm.generate(language: "uk"); await wait(vm)
        XCTAssertEqual(vm.state, .preview)
    }

    func testChangesAfterPreviewBlockApplyAndPreserveNewNotes() async throws {
        let (repo, proposal) = try fixture()
        let vm = model(repo, proposal, OptimizationStub(proposal: proposal))
        vm.generate(language: "uk"); await wait(vm)
        let day = ItineraryDay(destinationID: proposal.input.destination.id, date: "2026-12-10", timeZoneID: "UTC")
        try repo.saveItineraryNotes("Manual edit", day: day, tripID: proposal.input.tripID)
        vm.checkFreshness()
        XCTAssertTrue(vm.isStale); XCTAssertFalse(vm.canApply); XCTAssertFalse(vm.apply())
        XCTAssertEqual(
            try repo.itineraryDays(tripID: proposal.input.tripID, destinationID: day.destinationID).first?.notes,
            "Manual edit",
        )
    }

    func testAccountClosureDisablesPreviewApply() async throws {
        let (repo, proposal) = try fixture()
        let vm = model(repo, proposal, OptimizationStub(proposal: proposal))
        vm.generate(language: "uk"); await wait(vm)
        repo.invalidate(); vm.checkFreshness()
        XCTAssertTrue(vm.isStale); XCTAssertFalse(vm.canApply); XCTAssertFalse(vm.apply()); XCTAssertNotNil(
            vm
                .errorMessage,
        )
    }
}

@MainActor private final class OptimizationStub: ItineraryGenerationService {
    let proposal: ItineraryProposal
    var calls = 0
    var failFirst = false
    var hold = false
    var continuation: CheckedContinuation<ItineraryProposal, Never>?
    var lastSettings: ItineraryGenerationSettings?
    init(proposal: ItineraryProposal) { self.proposal = proposal }
    func generate(
        tripID _: UUID,
        destinationID _: UUID,
        timeZoneID _: String,
        settings: ItineraryGenerationSettings,
    ) async throws -> ItineraryProposal {
        calls += 1; lastSettings = settings
        if hold {
            return await withCheckedContinuation { continuation = $0 }
        }
        if failFirst, calls == 1 {
            throw ItineraryGenerationError.invalidResponse
        }
        return proposal
    }
}
