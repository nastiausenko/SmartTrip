#if DEBUG
import Foundation

@MainActor
final class PreviewTripRepository: TripRepository {
    private var trips: [TripPlan]

    init(trips: [TripPlan] = []) {
        self.trips = trips
    }

    func saveChecklist(_ checklist: Checklist, tripID: UUID) throws {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { throw TripRepositoryError.tripNotFound }
        trips[index].checklists.removeAll { $0.id == checklist.id }
        trips[index].checklists.append(checklist)
    }
    func deleteChecklist(id: UUID, tripID: UUID) throws {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { throw TripRepositoryError.tripNotFound }
        trips[index].checklists.removeAll { $0.id == id }
    }

    func fetchTrips() throws -> [TripPlan] { trips }

    func fetchTrip(id: UUID) throws -> TripPlan? {
        trips.first { $0.id == id }
    }

    func save(_ trip: TripPlan) throws {
        try trip.validate()
        var trip = trip
        trip.checklists = trips.first(where: { $0.id == trip.id })?.checklists ?? Checklist.defaultsForNewTrip()
        trips.removeAll { $0.id == trip.id }
        trips.append(trip)
    }

    func deleteTrip(id: UUID) throws {
        trips.removeAll { $0.id == id }
    }
}

struct PreviewLocationSearchService: LocationSearchService {
    func search(query: String) async throws -> [LocationCandidate] { [] }
}
#endif
