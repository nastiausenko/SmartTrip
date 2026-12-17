@testable import SmartTrip
import XCTest

@MainActor
final class TripEditingTests: XCTestCase {
    func testUndatedTripUsesExistingDestinationDatesWhenEditing() async throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        let trip = TripPlan(name: "In progress", destinations: [
            DestinationPlan(name: "Vienna", arrivalDate: yesterday, departureDate: tomorrow)
        ])
        var saved: TripPlan?
        let editor = TripEditorViewModel(trip: trip) { saved = $0 }
        XCTAssertEqual(editor.earliestStartDate, yesterday)
        XCTAssertNil(editor.draft.startDate)
        XCTAssertTrue(editor.save())
        XCTAssertNil(saved?.startDate, "Editing must not fill optional dates automatically")
        editor.draft.startDate = yesterday
        XCTAssertTrue(editor.save(), "The existing inferred start date is valid")
        XCTAssertEqual(saved?.startDate, yesterday)
        editor.draft.startDate = try XCTUnwrap(calendar.date(byAdding: .day, value: -2, to: today))
        XCTAssertFalse(editor.save(), "An unrelated new past date is still rejected")
    }

    func testImmediateDestinationChangesPersistOrderAndPreserveStateOnFailure() throws {
        enum Failure: Error { case unavailable }
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        var original = TripPlan(name: "Route", destinations: [
            DestinationPlan(name: "Rome"), DestinationPlan(name: "Paris"), DestinationPlan(name: "Vienna"),
        ])
        try repository.save(original)
        original = try XCTUnwrap(repository.fetchTrip(id: original.id))
        let parent = MyTripsViewModel(repository: repository)
        parent.load()
        var rejectSave = true
        let model = DestinationsViewModel(trip: original) { trip in
            if rejectSave {
                throw Failure.unavailable
            }
            try parent.save(trip)
        }

        XCTAssertFalse(model.moveDestinations(from: IndexSet(integer: 0), to: 3))
        model.deleteDestination(id: original.destinations[0].id)
        XCTAssertThrowsError(try model.saveDestination(DestinationPlan(name: "Berlin")))
        XCTAssertEqual(model.trip, original)
        XCTAssertEqual(try repository.fetchTrip(id: original.id), original)
        XCTAssertEqual(parent.trips, [original])
        XCTAssertNotNil(model.errorMessage)

        rejectSave = false
        XCTAssertTrue(model.moveDestinations(from: IndexSet(integer: 0), to: 3))
        XCTAssertEqual(model.trip.destinations.map(\.id), [
            original.destinations[1].id, original.destinations[2].id, original.destinations[0].id,
        ])
        XCTAssertEqual(try repository.fetchTrip(id: original.id), model.trip)
        XCTAssertEqual(parent.trips, [model.trip])
        XCTAssertNil(model.errorMessage)

        var edited = original.destinations[1]
        edited.coordinate = GeographicCoordinate(latitude: 48.86, longitude: 2.35)
        try model.saveDestination(edited)
        model.deleteDestination(id: original.destinations[2].id)
        XCTAssertEqual(try repository.fetchTrip(id: original.id), model.trip)
        XCTAssertEqual(parent.trips, [model.trip])
        XCTAssertEqual(model.trip.destinations.map(\.id), [edited.id, original.destinations[0].id])
        XCTAssertEqual(model.trip.destinations.first?.coordinate, edited.coordinate)
    }

    func testDraftIsIndependentAndSavingPreservesIdentityOrderAndCoordinates() throws {
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        var original = TripPlan(name: "Original", destinations: [
            DestinationPlan(name: "Rome"), DestinationPlan(name: "Paris"), DestinationPlan(name: "Berlin"),
        ])
        try repository.save(original)
        original = try XCTUnwrap(repository.fetchTrip(id: original.id))
        let list = MyTripsViewModel(repository: repository)
        list.load()

        let canceled = TripEditorViewModel(trip: original, onSave: list.save)
        canceled.draft.name = "Discard this"
        canceled.removeDestination(id: original.destinations[0].id)
        XCTAssertEqual(try repository.fetchTrip(id: original.id), original)
        XCTAssertEqual(list.trips, [original])

        let editor = TripEditorViewModel(trip: original, onSave: list.save)
        editor.draft.name = "Updated"
        var paris = original.destinations[1]
        paris.coordinate = GeographicCoordinate(latitude: 48.86, longitude: 2.35)
        try editor.updateDestination(paris)
        editor.moveDestination(id: paris.id, by: -1)
        editor.removeDestination(id: original.destinations[2].id)
        let newStop = DestinationPlan(
            name: "Vienna",
            coordinate: GeographicCoordinate(latitude: 48.2, longitude: 16.37),
        )
        try editor.updateDestination(newStop)
        XCTAssertEqual(try repository.fetchTrip(id: original.id), original)
        XCTAssertTrue(editor.save())
        let saved = try XCTUnwrap(repository.fetchTrip(id: original.id))
        XCTAssertEqual(saved.id, original.id)
        XCTAssertEqual(saved.destinations.map(\.id), [paris.id, original.destinations[0].id, newStop.id])
        XCTAssertEqual(saved.destinations.first?.coordinate, paris.coordinate)
        XCTAssertEqual(list.trips, [saved])
    }

    func testFailedSaveKeepsDraftAndStoredTripUntilSuccessfulRetry() throws {
        enum Failure: Error { case unavailable }
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        var original = TripPlan(name: "Saved")
        try repository.save(original)
        original = try XCTUnwrap(repository.fetchTrip(id: original.id))
        var rejectSave = true
        let editor = TripEditorViewModel(trip: original) { trip in
            if rejectSave {
                throw Failure.unavailable
            }
            try repository.save(trip)
        }
        editor.draft.name = "Changed"
        XCTAssertFalse(editor.save())
        XCTAssertEqual(editor.draft.name, "Changed")
        XCTAssertNotNil(editor.errorMessage)
        XCTAssertEqual(try repository.fetchTrip(id: original.id), original)
        rejectSave = false
        XCTAssertTrue(editor.save())
        XCTAssertNil(editor.errorMessage)
        XCTAssertEqual(try repository.fetchTrip(id: original.id)?.name, "Changed")
    }

    func testLocationSelectionRejectsStaleResultsAndClearsCoordinatesAfterNameChange() async throws {
        let service = ControlledLocationSearchService()
        let original = DestinationPlan(
            name: "Rome",
            country: "Italy",
            coordinate: GeographicCoordinate(latitude: 41.9, longitude: 12.5),
        )
        let editor = DestinationEditorViewModel(destination: original, searchService: service)
        let arrival = Date(timeIntervalSince1970: 1_800_000_000)
        editor.draft.arrivalDate = arrival
        XCTAssertEqual(editor.destinationToSave()?.coordinate, original.coordinate)

        let started = expectation(description: "Search started")
        service.onStart = { started.fulfill() }
        editor.updateQuery("Kyiv")
        let search = Task { await editor.search() }
        defer { search.cancel(); service.complete(with: []) }
        await fulfillment(of: [started], timeout: 3)
        let paris = LocationCandidate(
            id: UUID(),
            name: "Paris",
            country: "France",
            address: nil,
            coordinate: GeographicCoordinate(latitude: 48.86, longitude: 2.35),
        )
        await editor.select(paris)
        service.complete(with: [LocationCandidate(
            id: UUID(),
            name: "Kyiv",
            country: "Ukraine",
            address: nil,
            coordinate: GeographicCoordinate(latitude: 50.45, longitude: 30.52),
        )])
        await search.value
        XCTAssertTrue(editor.results.isEmpty)
        let selected = try XCTUnwrap(editor.destinationToSave())
        XCTAssertEqual(selected.id, original.id)
        XCTAssertEqual(selected.coordinate, paris.coordinate)
        XCTAssertEqual(selected.country, "France")
        XCTAssertEqual(selected.arrivalDate, arrival)

        editor.updateQuery("Another place")
        let unresolved = try XCTUnwrap(editor.destinationToSave())
        XCTAssertNil(unresolved.coordinate)
        XCTAssertNil(unresolved.country)
        XCTAssertEqual(unresolved.id, original.id)
        await editor.select(LocationCandidate(
            id: UUID(),
            name: "Invalid",
            country: nil,
            address: nil,
            coordinate: GeographicCoordinate(latitude: 100, longitude: 0),
        ))
        XCTAssertNil(editor.draft.coordinate)
        XCTAssertNotNil(editor.resolutionErrorMessage)
    }

    func testAutocompleteResolvesOnlySelectedSuggestionAndIgnoresLateCoordinates() async {
        let service = ControlledLocationSearchService()
        let editor = DestinationEditorViewModel(destination: nil, searchService: service)
        let kyiv = LocationCandidate(id: UUID(), name: "Київ", country: nil, address: "Україна", coordinate: nil)
        let kyivka = LocationCandidate(
            id: UUID(),
            name: "Київка",
            country: nil,
            address: "Київська область, Україна",
            coordinate: nil,
        )
        editor.updateQuery("Ки")
        let started = expectation(description: "Suggestions requested")
        service.onStart = { started.fulfill() }
        let search = Task { await editor.search() }
        defer { search.cancel(); editor.cancel(); service.completeResolution(with: kyiv); service.complete(with: []) }
        await fulfillment(of: [started], timeout: 3)
        XCTAssertTrue(editor.isSearching)
        XCTAssertFalse(editor.hasSearched)
        XCTAssertTrue(editor.results.isEmpty)
        service.complete(with: [kyiv, kyivka])
        await search.value
        XCTAssertEqual(editor.results.map(\.name), ["Київ", "Київка"])
        XCTAssertFalse(editor.isSearching)
        XCTAssertTrue(editor.hasSearched)

        let resolving = expectation(description: "Selected suggestion requested")
        service.onResolve = { resolving.fulfill() }
        let selection = Task { await editor.select(kyiv) }
        await fulfillment(of: [resolving], timeout: 3)
        XCTAssertTrue(editor.isResolving)
        XCTAssertFalse(editor.canSave)
        XCTAssertNil(editor.destinationToSave())
        let coordinate = GeographicCoordinate(latitude: 50.45, longitude: 30.52)
        service.completeResolution(with: LocationCandidate(
            id: kyiv.id,
            name: kyiv.name,
            country: "Україна",
            address: kyiv.address,
            coordinate: coordinate,
        ))
        await selection.value
        XCTAssertEqual(editor.destinationToSave()?.coordinate, coordinate)
        XCTAssertEqual(editor.draft.country, "Україна")

        let resolvingAgain = expectation(description: "Another suggestion requested")
        service.onResolve = { resolvingAgain.fulfill() }
        let lateSelection = Task { await editor.select(kyivka) }
        await fulfillment(of: [resolvingAgain], timeout: 3)
        editor.updateQuery("London")
        service.completeResolution(with: LocationCandidate(
            id: kyivka.id,
            name: kyivka.name,
            country: "Україна",
            address: kyivka.address,
            coordinate: coordinate,
        ))
        await lateSelection.value
        XCTAssertEqual(editor.draft.name, "London")
        XCTAssertNil(editor.draft.coordinate)
        XCTAssertNil(editor.resolutionErrorMessage)
        XCTAssertNil(editor.searchErrorMessage)
    }
}

@MainActor
private final class ControlledLocationSearchService: LocationSearchService {
    var onStart: (() -> Void)?
    var onResolve: (() -> Void)?
    private var continuation: CheckedContinuation<[LocationCandidate], Error>?
    private var resolutionContinuation: CheckedContinuation<LocationCandidate, Error>?

    func search(query _: String) async throws -> [LocationCandidate] {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            onStart?()
        }
    }

    func complete(with candidates: [LocationCandidate]) {
        continuation?.resume(returning: candidates)
        continuation = nil
    }

    func resolve(_ candidate: LocationCandidate) async throws -> LocationCandidate {
        if let coordinate = candidate.coordinate {
            guard coordinate.isValid else {
                throw LocationSearchError.locationUnavailable
            }
            return candidate
        }
        return try await withCheckedThrowingContinuation { continuation in
            resolutionContinuation = continuation
            onResolve?()
        }
    }

    func completeResolution(with candidate: LocationCandidate) {
        resolutionContinuation?.resume(returning: candidate)
        resolutionContinuation = nil
    }
}
