import Foundation

enum TripStatus {
    case planning, upcoming, inProgress, completed
}

struct TripSchedule {
    var calendar: Calendar = .current

    func isValid(startDate: Date?, endDate: Date?) -> Bool {
        guard let startDate, let endDate else { return true }
        return calendar.startOfDay(for: startDate) <= calendar.startOfDay(for: endDate)
    }

    func status(for trip: TripPlan, now: Date) -> TripStatus {
        guard let start = trip.startDate, let end = trip.endDate,
              isValid(startDate: start, endDate: end) else { return .planning }
        let today = calendar.startOfDay(for: now)
        if today < calendar.startOfDay(for: start) { return .upcoming }
        if today > calendar.startOfDay(for: end) { return .completed }
        return .inProgress
    }

    func nights(startDate: Date?, endDate: Date?) -> Int? {
        guard let startDate, let endDate, isValid(startDate: startDate, endDate: endDate) else { return nil }
        return calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: startDate), to: calendar.startOfDay(for: endDate)
        ).day
    }

    func days(startDate: Date?, endDate: Date?) -> Int? {
        nights(startDate: startDate, endDate: endDate).map { $0 + 1 }
    }

    func daysUntilStart(of trip: TripPlan, now: Date) -> Int? {
        guard let start = trip.startDate else { return nil }
        return calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: start)
        ).day
    }

    func currentDay(of trip: TripPlan, now: Date) -> Int? {
        guard status(for: trip, now: now) == .inProgress,
              let offset = nights(startDate: trip.startDate, endDate: now) else { return nil }
        return offset + 1
    }
}
