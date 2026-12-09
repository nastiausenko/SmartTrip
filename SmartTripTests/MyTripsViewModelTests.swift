@testable import SmartTrip
import XCTest

/// Async entry points avoid the Swift 6.2 synchronous XCTest MainActor deinit crash.
@MainActor
final class MyTripsViewModelTests: XCTestCase {
    func testLoadFailureKeepsPreviouslyLoadedTripsAndRetryClearsError() {
        let repository = StubTripRepository()
        repository.trips = [TripPlan(name: "Saved")]
        let model = MyTripsViewModel(repository: repository)
        model.load()
        repository.shouldFail = true
        model.load()
        XCTAssertEqual(model.trips, repository.trips)
        XCTAssertNotNil(model.loadErrorMessage)
        repository.shouldFail = false
        model.load()
        XCTAssertNil(model.loadErrorMessage)
    }

    func testDeleteFailureKeepsTripAndSuccessfulDeleteUpdatesList() throws {
        let repository = StubTripRepository()
        let trip = TripPlan(name: "Saved")
        repository.trips = [trip]
        let model = MyTripsViewModel(repository: repository)
        model.load()
        repository.shouldFail = true
        XCTAssertThrowsError(try model.deleteTrip(id: trip.id))
        XCTAssertEqual(model.trips, [trip])
        repository.shouldFail = false
        try model.deleteTrip(id: trip.id)
        XCTAssertTrue(model.trips.isEmpty)
    }

    func testGroupingIncludesUndatedPlansAndSaveRefreshesList() throws {
        let repository = StubTripRepository()
        let model = MyTripsViewModel(repository: repository)
        let undated = TripPlan(name: "Idea")
        try model.save(undated)
        XCTAssertEqual(model.upcomingTrips(now: Date()), [undated])
        XCTAssertTrue(model.currentTrips(now: Date()).isEmpty)
        XCTAssertTrue(model.pastTrips(now: Date()).isEmpty)
    }
}

@MainActor
private final class StubTripRepository: TripRepository {
    func appendPackingItems(
        _: [ChecklistItem],
        tripID _: UUID,
        checklistID _: UUID?,
        createIfMissing _: Bool,
    ) throws -> PackingListAdditionResult {
        throw ChecklistError.notFound
    }

    enum Failure: Error { case unavailable }
    var trips: [TripPlan] = []
    var shouldFail = false

    func saveChecklist(_ checklist: Checklist, tripID: UUID) throws {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else {
            throw TripRepositoryError.tripNotFound
        }
        trips[index].checklists.removeAll { $0.id == checklist.id }
        trips[index].checklists.append(checklist)
    }

    func deleteChecklist(id: UUID, tripID: UUID) throws {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else {
            throw TripRepositoryError.tripNotFound
        }
        trips[index].checklists.removeAll { $0.id == id }
    }

    func fetchTrips() throws -> [TripPlan] {
        if shouldFail {
            throw Failure.unavailable
        }
        return trips
    }

    func fetchTrip(id: UUID) throws -> TripPlan? {
        if shouldFail {
            throw Failure.unavailable
        }
        return trips.first { $0.id == id }
    }

    func save(_ trip: TripPlan) throws {
        if shouldFail {
            throw Failure.unavailable
        }
        trips.removeAll { $0.id == trip.id }
        trips.append(trip)
    }

    func deleteTrip(id: UUID) throws {
        if shouldFail {
            throw Failure.unavailable
        }
        trips.removeAll { $0.id == id }
    }
}
