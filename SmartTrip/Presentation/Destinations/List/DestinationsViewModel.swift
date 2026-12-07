import SwiftUI
import Observation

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

    func deleteDestination(id: UUID) {
        var updated = trip
        updated.destinations.removeAll { $0.id == id }
        do {
            try persist(updated)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func moveDestinations(from offsets: IndexSet, to destination: Int) -> Bool {
        var updated = trip
        updated.destinations.move(fromOffsets: offsets, toOffset: destination)
        do {
            try persist(updated)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func persist(_ updated: TripPlan) throws {
        try onSave(updated)
        trip = updated
        errorMessage = nil
    }
}
