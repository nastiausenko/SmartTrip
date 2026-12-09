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

    func testDatePolicyAcceptsTodayRejectsYesterdayAndPreservesHistoricalDates() throws {
        let schedule = TripSchedule()
        let today = Calendar.current.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: today))
        XCTAssertNoThrow(try schedule.validateEditedDate(today, original: nil))
        XCTAssertThrowsError(try schedule.validateEditedDate(yesterday, original: nil))
        XCTAssertNoThrow(try schedule.validateEditedDate(yesterday, original: yesterday))
    }
}
