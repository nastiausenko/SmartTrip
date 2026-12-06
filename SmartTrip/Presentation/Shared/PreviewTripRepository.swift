#if DEBUG
import Foundation

@MainActor
final class PreviewTripRepository: TripRepository {
    private var trips: [TripPlan]

    init(trips: [TripPlan] = []) {
        self.trips = trips
    }

    func fetchTrips() throws -> [TripPlan] { trips }

    func fetchTrip(id: UUID) throws -> TripPlan? {
        trips.first { $0.id == id }
    }

    func save(_ trip: TripPlan) throws {
        try trip.validate()
        trips.removeAll { $0.id == trip.id }
        trips.append(trip)
    }

    func deleteTrip(id: UUID) throws {
        trips.removeAll { $0.id == id }
    }
}

struct PreviewLocationSearchService: LocationSearchService {
    func search(query: String, addressesOnly: Bool) async throws -> [LocationCandidate] { [] }
}
#endif
