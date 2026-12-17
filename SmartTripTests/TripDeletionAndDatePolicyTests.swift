@testable import SmartTrip
import SwiftData
import XCTest

@MainActor
final class TripDeletionAndDatePolicyTests: XCTestCase {
    func testDeletionRemovesGeneratedItineraryAndPreservesOtherTrip() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let deleted = TripPlan(name: "Delete", destinations: [DestinationPlan(name: "Paris")])
        let retained = TripPlan(name: "Keep", destinations: [DestinationPlan(name: "Rome")])
        try repository.save(deleted)
        try repository.save(retained)
        do {
            let context = ModelContext(container)
            for trip in [deleted, retained] {
                let destination = try XCTUnwrap(trip.destinations.first)
                var day = ItineraryDay(destinationID: destination.id, date: "2026-12-08", timeZoneID: "Europe/Kyiv")
                day.items = [ItineraryItem(title: "Generated visit", isAISuggested: true)]
                try context.insert(ItineraryDayRecord(tripID: trip.id, day: day))
            }
            try context.save()
        }
        try repository.deleteTrip(id: deleted.id)
        let fresh = ModelContext(container)
        XCTAssertEqual(try repository.fetchTrips().map(\.id), [retained.id])
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<ItineraryDayRecord>()).map(\.tripID), [retained.id])
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<DestinationRecord>()).map(\.name), ["Rome"])
    }

    func testDestinationDeletionCascadesItsPlanAndPreservesOtherPlans() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let removed = DestinationPlan(name: "Paris")
        let retained = DestinationPlan(name: "Rome")
        var trip = TripPlan(name: "Trip", destinations: [removed, retained])
        let otherDestination = DestinationPlan(name: "London")
        let otherTrip = TripPlan(name: "Other", destinations: [otherDestination])
        try repository.save(trip)
        try repository.save(otherTrip)
        let context = ModelContext(container)
        for (tripID, destinationID) in [(trip.id, removed.id), (trip.id, retained.id), (otherTrip.id, otherDestination.id)] {
            var day = ItineraryDay(destinationID: destinationID, date: "2026-12-08", timeZoneID: "Europe/Kyiv", notes: "Keep with its destination")
            day.items = [ItineraryItem(title: "Generated visit", isAISuggested: true), ItineraryItem(title: "Custom visit")]
            try context.insert(ItineraryDayRecord(tripID: tripID, day: day))
        }
        try context.insert(ItineraryDayRecord(tripID: trip.id, day: ItineraryDay(
            destinationID: removed.id, date: "2026-12-09", timeZoneID: "Europe/Kyiv", notes: "Notes only"
        )))
        try context.save()
        let retainedPlan = try repository.itineraryDays(tripID: trip.id, destinationID: retained.id)
        let otherPlan = try repository.itineraryDays(tripID: otherTrip.id, destinationID: otherDestination.id)

        trip.destinations.removeAll { $0.id == removed.id }
        try repository.save(trip)

        let remaining = try ModelContext(container).fetch(FetchDescriptor<ItineraryDayRecord>())
        XCTAssertEqual(remaining.count, 2)
        XCTAssertFalse(remaining.contains { $0.destinationID == removed.id })
        XCTAssertEqual(try repository.itineraryDays(tripID: trip.id, destinationID: retained.id), retainedPlan)
        XCTAssertEqual(try repository.itineraryDays(tripID: otherTrip.id, destinationID: otherDestination.id), otherPlan)
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.destinations.map(\.id), [retained.id])
    }

    func testFailedDestinationDeletionRollsBackPlanRemoval() throws {
        let container = try TripPersistence.makeContainer(inMemory: true)
        let repository = SwiftDataTripRepository(container: container)
        let removed = DestinationPlan(name: "Paris")
        let foreign = DestinationPlan(name: "Rome")
        var trip = TripPlan(name: "Trip", destinations: [removed])
        try repository.save(trip)
        try repository.save(TripPlan(name: "Other", destinations: [foreign]))
        let day = ItineraryDay(destinationID: removed.id, date: "2026-12-08", timeZoneID: "Europe/Kyiv", notes: "Preserve after failure")
        try repository.saveItineraryDay(day, tripID: trip.id)

        trip.destinations = [foreign]
        XCTAssertThrowsError(try repository.save(trip))

        XCTAssertEqual(try repository.itineraryDays(tripID: trip.id, destinationID: removed.id), [day])
        XCTAssertEqual(try repository.fetchTrip(id: trip.id)?.destinations.map(\.id), [removed.id])
    }

    func testEditingHistoricalDatesKeepsAValidPickerRange() async throws {
        let schedule = TripSchedule()
        let today = Calendar.current.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: today))
        XCTAssertEqual(schedule.earliestEditableDate(original: yesterday, now: today), yesterday)
        XCTAssertEqual(schedule.earliestEditableDate(original: nil, now: today), today)
        XCTAssertNoThrow(try schedule.validateEditedDate(yesterday, original: yesterday, now: today))
        XCTAssertThrowsError(try schedule.validateEditedDate(yesterday, original: nil, now: today))
    }

    func testDatePolicyAcceptsTodayRejectsYesterdayAndPreservesHistoricalDates() throws {
        let schedule = TripSchedule()
        let today = Calendar.current.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: today))
        XCTAssertNoThrow(try schedule.validateEditedDate(today, original: nil))
        XCTAssertThrowsError(try schedule.validateEditedDate(yesterday, original: nil))
        XCTAssertNoThrow(try schedule.validateEditedDate(yesterday, original: yesterday))
    }
}
