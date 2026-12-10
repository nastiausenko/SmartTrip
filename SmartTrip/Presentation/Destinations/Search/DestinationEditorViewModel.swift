import Foundation
import Observation

@MainActor
@Observable
final class DestinationEditorViewModel {
    var draft: DestinationPlan
    private(set) var searchText: String
    private(set) var results: [LocationCandidate] = []
    private(set) var isSearching = false
    private(set) var isResolving = false
    private(set) var hasSearched = false
    private(set) var searchErrorMessage: String?
    var resolutionErrorMessage: String?
    var saveErrorMessage: String?
    private let original: DestinationPlan?
    private let tripContext: TripPlan?
    private let searchService: any LocationSearchService
    private var confirmedName: String?
    private var activeSearchID: UUID?
    private var activeSelectionID: UUID?
    private var resolutionTask: Task<LocationCandidate, Error>?

    init(destination: DestinationPlan?, searchService: any LocationSearchService, trip: TripPlan? = nil) {
        original = destination
        tripContext = trip
        let draft = destination ?? DestinationPlan(name: "")
        self.draft = draft
        searchText = draft.name
        confirmedName = destination?.name
        self.searchService = searchService
    }

    private var scheduleTrip: TripPlan {
        var trip = tripContext ?? TripPlan(name: "")
        if let index = trip.destinations.firstIndex(where: { $0.id == draft.id }) {
            trip.destinations[index] = draft
        } else {
            trip.destinations.append(draft)
        }
        return trip
    }

    private var scheduleConflict: TripSchedule.Conflict? {
        TripSchedule().conflicts(in: scheduleTrip)
            .first { $0.destinationIDs.isEmpty || $0.destinationIDs.contains(draft.id) }
    }

    var dateConflictMessage: String? { scheduleConflict?.localizedDescription }
    var earliestArrivalDate: Date { TripSchedule().earliestEditableDate(original: original?.arrivalDate) }
    var earliestDepartureDate: Date { TripSchedule().earliestEditableDate(original: original?.departureDate) }
    var arrivalLimits: TripSchedule.DateLimits { TripSchedule().limits(for: .arrival(draft.id), in: scheduleTrip) }
    var departureLimits: TripSchedule.DateLimits { TripSchedule().limits(for: .departure(draft.id), in: scheduleTrip) }

    var canSave: Bool {
        !isResolving && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func updateQuery(_ text: String) {
        guard text != searchText else {
            return
        }
        cancel()
        searchText = text
        draft.name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        resolutionErrorMessage = nil
        if text != confirmedName {
            confirmedName = nil
            draft.country = nil
            draft.coordinate = nil
        }
    }

    func dismissSuggestions() {
        activeSearchID = nil
        results = []
        hasSearched = false
        searchErrorMessage = nil
        isSearching = false
    }

    func cancel() {
        dismissSuggestions()
        activeSelectionID = nil
        resolutionTask?.cancel()
        resolutionTask = nil
        isResolving = false
    }

    func select(_ candidate: LocationCandidate) async {
        cancel()
        let requestID = UUID()
        activeSelectionID = requestID
        isResolving = true
        resolutionErrorMessage = nil
        confirmedName = candidate.name
        searchText = candidate.name
        draft.name = candidate.name
        draft.country = nil
        draft.coordinate = nil
        let task = Task { try await searchService.resolve(candidate) }
        resolutionTask = task
        defer {
            if activeSelectionID == requestID {
                activeSelectionID = nil
                resolutionTask = nil
                isResolving = false
            }
        }
        do {
            let resolved = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard !Task.isCancelled, activeSelectionID == requestID else {
                return
            }
            guard let coordinate = resolved.coordinate, coordinate.isValid,
                  !resolved.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                throw LocationSearchError.locationUnavailable
            }
            confirmedName = resolved.name
            searchText = resolved.name
            draft.name = resolved.name
            draft.country = resolved.country
            draft.coordinate = coordinate
        } catch {
            guard !Task.isCancelled, !task.isCancelled, activeSelectionID == requestID else {
                return
            }
            confirmedName = nil
            resolutionErrorMessage = L10n.error(error)
        }
    }

    func search() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2, !isResolving else {
            return
        }
        let requestID = UUID()
        activeSearchID = requestID
        isSearching = true
        results = []
        hasSearched = false
        searchErrorMessage = nil
        defer {
            if activeSearchID == requestID {
                isSearching = false
            }
        }
        do {
            try await Task.sleep(for: .milliseconds(300))
            let candidates = try await searchService.search(query: query)
            guard !Task.isCancelled, activeSearchID == requestID else {
                return
            }
            results = candidates.filter {
                ($0.coordinate == nil || $0.coordinate?.isValid == true)
                    && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            hasSearched = true
        } catch {
            guard !Task.isCancelled, activeSearchID == requestID else {
                return
            }
            results = []
            searchErrorMessage = L10n.text("Couldn't search for places. Try again.")
        }
    }

    func destinationToSave() -> DestinationPlan? {
        guard !isResolving else {
            return nil
        }
        do {
            try draft.validate()
            if let conflict = scheduleConflict {
                throw conflict
            }
            try TripSchedule().validateEditedDate(draft.arrivalDate, original: original?.arrivalDate)
            try TripSchedule().validateEditedDate(draft.departureDate, original: original?.departureDate)
            saveErrorMessage = nil
            return draft
        } catch {
            saveErrorMessage = L10n.error(error)
            return nil
        }
    }
}
