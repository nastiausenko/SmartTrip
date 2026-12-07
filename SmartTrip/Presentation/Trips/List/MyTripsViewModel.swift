import Foundation
import Observation

@MainActor
@Observable
final class MyTripsViewModel {
    private(set) var trips: [TripPlan] = []
    var loadErrorMessage: String?
    private let repository: any TripRepository
    private let schedule: TripSchedule

    init(repository: any TripRepository, calendar: Calendar = .current) {
        self.repository = repository
        self.schedule = TripSchedule(calendar: calendar)
    }

    func load() {
        do {
            trips = try repository.fetchTrips()
            loadErrorMessage = nil
        } catch {
            loadErrorMessage = error.localizedDescription
        }
    }

    func save(_ trip: TripPlan) throws {
        try repository.save(trip)
        if let index = trips.firstIndex(where: { $0.id == trip.id }) {
            trips[index] = trip
        } else {
            trips.append(trip)
        }
        load()
    }

    func deleteTrip(id: UUID) throws {
        try repository.deleteTrip(id: id)
        trips.removeAll { $0.id == id }
    }

    func currentTrips(now: Date) -> [TripPlan] {
        trips.filter { schedule.status(for: $0, now: now) == .inProgress }
    }

    func upcomingTrips(now: Date) -> [TripPlan] {
        trips.filter {
            let status = schedule.status(for: $0, now: now)
            return status == .upcoming || status == .planning
        }
    }

    func pastTrips(now: Date) -> [TripPlan] {
        trips.filter { schedule.status(for: $0, now: now) == .completed }
            .sorted { ($0.endDate ?? .distantPast) > ($1.endDate ?? .distantPast) }
    }
}
