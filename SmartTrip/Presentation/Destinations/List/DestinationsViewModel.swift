import Observation
import SwiftUI

@MainActor
@Observable
final class DestinationsViewModel {
    private(set) var trip: TripPlan
    var errorMessage: String?
    private let onSave: (TripPlan) throws -> Void

    init(trip: TripPlan, onSave: @escaping (TripPlan) throws -> Void) {
        self.trip = trip
        self.onSave = onSave
    }

    func saveDestination(_ destination: DestinationPlan) throws {
        var updated = trip
        if let index = updated.destinations.firstIndex(where: { $0.id == destination.id }) {
            updated.destinations[index] = destination
        } else {
            updated.destinations.append(destination)
        }
        try persist(updated)
    }

    @discardableResult
    func deleteDestination(id: UUID) -> Bool {
        var updated = trip
        updated.destinations.removeAll { $0.id == id }
        do {
            try persist(updated)
            return true
        } catch {
            errorMessage = L10n.error(error)
            return false
        }
    }

    func reload(using repository: any TripRepository) {
        do {
            guard let updated = try repository.fetchTrip(id: trip.id) else {
                throw TripRepositoryError.tripNotFound
            }
            trip = updated
            errorMessage = nil
        } catch {
            errorMessage = L10n.error(error)
        }
    }

    func checklistItems(for destinationID: UUID) -> [ChecklistItem] {
        let filter = ChecklistFilter.destination(destinationID)
        var seen = Set<UUID>()
        return trip.checklists.flatMap(\.items).filter { filter.includes($0) && seen.insert($0.id).inserted }
    }

    func moveDestinations(from offsets: IndexSet, to destination: Int) -> Bool {
        var updated = trip
        updated.destinations.move(fromOffsets: offsets, toOffset: destination)
        do {
            try persist(updated)
            return true
        } catch {
            errorMessage = L10n.error(error)
            return false
        }
    }

    private func persist(_ updated: TripPlan) throws {
        try updated.validate()
        try onSave(updated)
        trip = updated
        errorMessage = nil
    }
}
