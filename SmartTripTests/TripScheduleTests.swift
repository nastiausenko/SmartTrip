@testable import SmartTrip
import XCTest

@MainActor
final class TripScheduleTests: XCTestCase {
    private func calendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Kyiv"))
        return calendar
    }

    private func date(_ day: Int, month: Int = 3, hour: Int = 12, calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)))
    }

    func testMissingOrPartialDatesRemainPlanning() throws {
        let calendar = try calendar()
        let schedule = TripSchedule(calendar: calendar)
        let now = try date(28, calendar: calendar)
        for trip in [
            TripPlan(name: "Unknown"),
            TripPlan(name: "Start only", startDate: now),
            TripPlan(name: "End only", endDate: now),
        ] {
            XCTAssertEqual(schedule.status(for: trip, now: now), .planning)
            XCTAssertNil(schedule.days(startDate: trip.startDate, endDate: trip.endDate))
            XCTAssertNil(schedule.currentDay(of: trip, now: now))
        }
    }

    func testStatusUsesInclusiveCalendarDayBoundaries() throws {
        let calendar = try calendar()
        let schedule = TripSchedule(calendar: calendar)
        let trip = try TripPlan(
            name: "Trip",
            startDate: date(28, hour: 20, calendar: calendar),
            endDate: date(30, hour: 1, calendar: calendar),
        )
        XCTAssertEqual(try schedule.status(for: trip, now: date(27, calendar: calendar)), .upcoming)
        XCTAssertEqual(try schedule.daysUntilStart(of: trip, now: date(27, calendar: calendar)), 1)
        XCTAssertEqual(try schedule.status(for: trip, now: date(28, hour: 0, calendar: calendar)), .inProgress)
        XCTAssertEqual(try schedule.status(for: trip, now: date(30, hour: 23, calendar: calendar)), .inProgress)
        XCTAssertEqual(try schedule.currentDay(of: trip, now: date(30, calendar: calendar)), 3)
        XCTAssertEqual(try schedule.status(for: trip, now: date(31, hour: 0, calendar: calendar)), .completed)
    }

    func testDurationAcrossDaylightSavingChangeUsesCalendarDays() throws {
        let calendar = try calendar()
        let schedule = TripSchedule(calendar: calendar)
        let start = try date(28, calendar: calendar)
        let end = try date(30, calendar: calendar)
        XCTAssertEqual(schedule.nights(startDate: start, endDate: end), 2)
        XCTAssertEqual(schedule.days(startDate: start, endDate: end), 3)
    }

    func testSameDayTripIgnoresHiddenTimeAndInvalidRangeHasNoDuration() throws {
        let calendar = try calendar()
        let schedule = TripSchedule(calendar: calendar)
        let late = try date(28, hour: 23, calendar: calendar)
        let early = try date(28, hour: 1, calendar: calendar)
        XCTAssertTrue(schedule.isValid(startDate: late, endDate: early))
        XCTAssertEqual(schedule.days(startDate: late, endDate: early), 1)
        XCTAssertFalse(try schedule.isValid(startDate: date(30, calendar: calendar), endDate: early))
        XCTAssertNil(try schedule.nights(startDate: date(30, calendar: calendar), endDate: early))
    }
}
