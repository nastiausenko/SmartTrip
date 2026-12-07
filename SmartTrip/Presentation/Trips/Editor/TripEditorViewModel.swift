import Foundation
import Observation

@MainActor
@Observable
final class TripEditorViewModel {
    var draft: TripPlan
    var errorMessage: String?
    private let onSave: (TripPlan) throws -> Void

    init(trip: TripPlan, onSave: @escaping (TripPlan) throws -> Void) {
        draft = trip
        self.onSave = onSave
    }

    var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func updateDestination(_ destination: DestinationPlan) {
        if let index = draft.destinations.firstIndex(where: { $0.id == destination.id }) {
            draft.destinations[index] = destination
        } else {
            draft.destinations.append(destination)
        }
    }

    func removeDestination(id: UUID) {
        draft.destinations.removeAll { $0.id == id }
    }

    func moveDestination(id: UUID, by offset: Int) {
        guard let index = draft.destinations.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard draft.destinations.indices.contains(target) else { return }
        let destination = draft.destinations.remove(at: index)
        draft.destinations.insert(destination, at: target)
    }

    func save() -> Bool {
        var trip = draft
        trip.name = trip.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = trip.tripDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        trip.tripDescription = description?.isEmpty == true ? nil : description
        for index in trip.destinations.indices {
            trip.destinations[index].name = trip.destinations[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            try trip.validate()
            try onSave(trip)
            draft = trip
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
