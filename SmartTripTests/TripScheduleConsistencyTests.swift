@testable import SmartTrip
import XCTest

@MainActor
final class TripScheduleConsistencyTests: XCTestCase {
    private var calendar: Calendar { WeatherPlanning.calendar }
    private func date(_ value: String) throws -> Date { try XCTUnwrap(WeatherPlanning.parse(value)) }
    private func stop(_ name: String, _ arrival: String?, _ departure: String?) throws -> DestinationPlan {
        try DestinationPlan(
            name: name,
            country: "Ukraine",
            arrivalDate: arrival.map(date),
            departureDate: departure.map(date),
        )
    }

    func testTransferDayAndGapsAreAllowedAndDurationIsInclusiveWholePeriod() throws {
        let stops = try [
            stop("Kyiv", "2026-03-01", "2026-03-03"),
            stop("Lviv", "2026-03-03", "2026-03-04"),
            stop("Odesa", "2026-03-08", "2026-03-10"),
        ]
        let trip = TripPlan(name: "Route", destinations: stops)
        let schedule = TripSchedule(calendar: calendar)
        try schedule.validate(trip)
        XCTAssertEqual(schedule.days(for: trip), 10)
        XCTAssertEqual(schedule.nights(for: trip), 9)
        XCTAssertEqual(schedule.availableRange(for: trip).start, try date("2026-03-01"))
        XCTAssertEqual(schedule.availableRange(for: trip).end, try date("2026-03-10"))
        let request = try PackingListContextBuilder(calendar: calendar).makeRequest(
            trip: trip,
            language: "uk",
            activities: [],
        )
        XCTAssertEqual(request.durationDays, 10)
        XCTAssertNil(trip.startDate)
        XCTAssertNil(trip.endDate)
    }

    func testOverlapsAndTripBoundsProduceSpecificConflictsAndPickerLimits() throws {
        let first = try stop("Kyiv", "2026-03-02", "2026-03-05")
        let second = try stop("Lviv", "2026-03-04", "2026-03-09")
        let schedule = TripSchedule(calendar: calendar)
        var trip = try TripPlan(
            name: "Route",
            destinations: [first, second],
            startDate: date("2026-03-01"),
            endDate: date("2026-03-08"),
        )
        let conflicts = schedule.conflicts(in: trip)
        XCTAssertTrue(
            conflicts
                .contains { $0.destinationIDs == [first.id, second.id] && $0.message.contains("arrival") },
        )
        XCTAssertTrue(conflicts.contains { $0.destinationIDs == [second.id] && $0.message.contains("trip end") })
        XCTAssertEqual(schedule.limits(for: .arrival(second.id), in: trip).earliest, try date("2026-03-05"))
        XCTAssertEqual(schedule.limits(for: .departure(first.id), in: trip).latest, try date("2026-03-04"))
        XCTAssertEqual(schedule.limits(for: .tripStart, in: trip).latest, try date("2026-03-02"))
        XCTAssertEqual(schedule.limits(for: .tripEnd, in: trip).earliest, try date("2026-03-09"))
        XCTAssertThrowsError(try trip.validate(calendar: calendar))
        XCTAssertEqual(trip.destinations[1].arrivalDate, second.arrivalDate)
        trip.startDate = try date("2026-03-03")
        XCTAssertTrue(
            schedule.conflicts(in: trip)
                .contains { $0.destinationIDs == [first.id] && $0.message.contains("trip start") },
        )
    }

    func testPartialBoundsAndUndatedOuterStopsUseAllAvailableKnownDates() throws {
        let known = try stop("Kyiv", "2026-03-28", "2026-03-30")
        var trip = TripPlan(
            name: "Partial",
            destinations: [
                DestinationPlan(name: "Undated first", country: "Ukraine"),
                known,
                DestinationPlan(name: "Undated last", country: "Ukraine"),
            ],
        )
        let schedule = TripSchedule(calendar: calendar)
        XCTAssertEqual(schedule.days(for: trip), 3)
        var request = try PackingListContextBuilder(calendar: calendar).makeRequest(
            trip: trip,
            language: "uk",
            activities: [],
        )
        XCTAssertEqual(request.durationDays, 3)
        XCTAssertNil(request.destinations[0].arrivalDate)
        XCTAssertNil(request.destinations[2].departureDate)
        trip.startDate = try date("2026-03-27")
        XCTAssertEqual(schedule.days(for: trip), 4)
        request = try PackingListContextBuilder(calendar: calendar).makeRequest(
            trip: trip,
            language: "uk",
            activities: [],
        )
        XCTAssertEqual(request.durationDays, 4)
        trip.startDate = nil
        trip.endDate = try date("2026-03-31")
        XCTAssertEqual(schedule.days(for: trip), 4)
        let halfDates = try TripPlan(
            name: "Half dates",
            destinations: [stop("First", nil, "2026-03-28"), stop("Second", "2026-03-30", nil)],
        )
        try schedule.validate(halfDates)
        XCTAssertEqual(schedule.days(for: halfDates), 3)
    }

    func testReorderRejectsConflictAndDoesNotPersistOrChangeDates() throws {
        let a = try stop("Kyiv", "2026-03-01", "2026-03-03")
        let b = try stop("Lviv", "2026-03-05", "2026-03-07")
        let trip = TripPlan(name: "Route", destinations: [a, b])
        var saves = 0
        let model = DestinationsViewModel(trip: trip) { _ in saves += 1 }
        XCTAssertFalse(model.moveDestinations(from: IndexSet(integer: 0), to: 2))
        XCTAssertEqual(model.trip.destinations, [a, b])
        XCTAssertNotNil(model.errorMessage)
        let editor = TripEditorViewModel(trip: trip) { _ in saves += 1 }
        editor.moveDestination(id: a.id, by: 1)
        XCTAssertEqual(editor.draft.destinations, [a, b])
        XCTAssertNotNil(editor.errorMessage)
        XCTAssertEqual(saves, 0)
    }

    func testLegacyTenDayTripWithEightySevenDayRouteFailsBeforeAIRequest() throws {
        let trip = try TripPlan(name: "Synthetic regression", destinations: [
            stop("First", "2026-08-01", "2026-08-03"), stop("Second", "2026-10-25", "2026-10-26"),
        ], startDate: date("2026-08-01"), endDate: date("2026-08-10"))
        let schedule = TripSchedule(calendar: calendar)
        let conflict = try XCTUnwrap(schedule.conflicts(in: trip).first)
        XCTAssertTrue(conflict.message.contains("Second"))
        XCTAssertTrue(conflict.message.contains("trip end"))
        XCTAssertThrowsError(try PackingListContextBuilder(calendar: calendar).makeRequest(
            trip: trip,
            language: "uk",
            activities: [],
        )) { error in
            XCTAssertEqual(error as? TripSchedule.Conflict, conflict)
        }
        var corrected = trip
        corrected.endDate = try date("2026-10-26")
        let request = try PackingListContextBuilder(calendar: calendar).makeRequest(
            trip: corrected,
            language: "uk",
            activities: [],
        )
        XCTAssertEqual(request.durationDays, 87)
        XCTAssertEqual(trip.endDate, try date("2026-08-10"))
    }

    func testRepositoryRejectsConflictingCreateAndEditWithoutChangingStoredDates() throws {
        let repository = try SwiftDataTripRepository(container: TripPersistence.makeContainer(inMemory: true))
        let destination = try stop("Kyiv", "2026-03-02", "2026-03-04")
        let original = try TripPlan(
            name: "Route",
            destinations: [destination],
            startDate: date("2026-03-01"),
            endDate: date("2026-03-05"),
        )
        try repository.save(original)
        var edited = original
        edited.destinations[0].departureDate = try date("2026-03-06")
        XCTAssertThrowsError(try repository.save(edited)) { XCTAssertTrue($0 is TripSchedule.Conflict) }
        let stored = try XCTUnwrap(repository.fetchTrip(id: original.id))
        XCTAssertEqual(stored.destinations[0].departureDate, destination.departureDate)
        XCTAssertEqual(stored.endDate, original.endDate)
        let invalidNewTrip = try TripPlan(name: "Invalid", destinations: [destination], endDate: date("2026-03-03"))
        XCTAssertThrowsError(try repository.save(invalidNewTrip))
        XCTAssertNil(try repository.fetchTrip(id: invalidNewTrip.id))
    }

    func testDestinationEditorReportsRouteConflictWithoutChangingOtherDate() throws {
        let first = try stop("First", "2026-03-01", "2026-03-05")
        let second = try stop("Second", "2026-03-05", "2026-03-08")
        let trip = TripPlan(name: "Route", destinations: [first, second])
        let editor = DestinationEditorViewModel(
            destination: second,
            searchService: PreviewLocationSearchService(),
            trip: trip,
        )
        editor.draft.arrivalDate = try date("2026-03-04")
        XCTAssertNil(editor.destinationToSave())
        XCTAssertTrue(editor.saveErrorMessage?.contains("First") == true)
        XCTAssertEqual(editor.draft.departureDate, second.departureDate)
        XCTAssertEqual(editor.arrivalLimits.earliest, try Calendar.current.startOfDay(for: date("2026-03-05")))
    }
}
