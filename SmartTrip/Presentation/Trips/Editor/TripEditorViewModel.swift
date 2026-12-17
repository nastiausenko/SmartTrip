import Foundation
import Observation

@MainActor
@Observable
final class TripEditorViewModel {
    var draft: TripPlan
    var errorMessage: String?
    private let original: TripPlan
    private let onSave: (TripPlan) throws -> Void

    init(trip: TripPlan, onSave: @escaping (TripPlan) throws -> Void) {
        original = trip
        draft = trip
        self.onSave = onSave
    }

    private var originalRange: (start: Date?, end: Date?) { TripSchedule().availableRange(for: original) }

    var earliestStartDate: Date { TripSchedule().earliestEditableDate(original: originalRange.start) }
    var earliestEndDate: Date { TripSchedule().earliestEditableDate(original: originalRange.end) }

    var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func updateDestination(_ destination: DestinationPlan) throws {
        var candidate = draft
        if let index = candidate.destinations
            .firstIndex(where: { $0.id == destination.id })
        {
            candidate.destinations[index] = destination
        } else {
            candidate.destinations.append(destination)
        }
        if let conflict = TripSchedule().conflicts(in: candidate)
            .first(where: { $0.destinationIDs.contains(destination.id) })
        {
            throw conflict
        }
        draft = candidate
        errorMessage = nil
    }

    func removeDestination(id: UUID) {
        draft.destinations.removeAll { $0.id == id }
    }

    func moveDestination(id: UUID, by offset: Int) {
        guard let index = draft.destinations.firstIndex(where: { $0.id == id }) else {
            return
        }
        let target = index + offset
        guard draft.destinations.indices.contains(target) else {
            return
        }
        var updated = draft
        let destination = updated.destinations.remove(at: index)
        updated.destinations.insert(destination, at: target)
        do { try TripSchedule().validate(updated); draft = updated; errorMessage = nil }
        catch { errorMessage = L10n.error(error) }
    }

    func save() -> Bool {
        var trip = draft
        trip.name = trip.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = trip.tripDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        trip.tripDescription = description?.isEmpty == true ? nil : description
        for index in trip.destinations.indices {
            trip.destinations[index].name = trip.destinations[index].name
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            let schedule = TripSchedule()
            try schedule.validateEditedDate(trip.startDate, original: originalRange.start)
            try schedule.validateEditedDate(trip.endDate, original: originalRange.end)
            for destination in trip.destinations {
                let previous = original.destinations.first { $0.id == destination.id }
                try schedule.validateEditedDate(destination.arrivalDate, original: previous?.arrivalDate)
                try schedule.validateEditedDate(destination.departureDate, original: previous?.departureDate)
            }
            try trip.validate()
            try onSave(trip)
            draft = trip
            errorMessage = nil
            return true
        } catch {
            errorMessage = L10n.error(error)
            return false
        }
    }
}
