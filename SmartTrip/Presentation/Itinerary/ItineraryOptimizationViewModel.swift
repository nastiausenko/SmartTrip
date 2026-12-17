import Foundation
import Observation

@MainActor @Observable final class ItineraryOptimizationViewModel: Identifiable {
    let id = UUID()
    enum State { case idle, loading, preview, applied, failed }
    var scope: ItineraryGenerationScope
    var placeSelection: ItineraryPlaceSelection = .combined
    var options = ItineraryGenerationOptions()
    private(set) var state: State = .idle
    private(set) var proposal: ItineraryProposal?
    private(set) var errorMessage: String?
    private(set) var isStale = false
    private let tripID: UUID
    private let destinationID: UUID
    private let timeZoneID: String
    private let selectedDate: String?
    @ObservationIgnored private let service: any ItineraryGenerationService?
    @ObservationIgnored private let repository: any ItineraryRepository?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    init(
        tripID: UUID,
        destinationID: UUID,
        timeZoneID: String,
        selectedDate: String?,
        scope: ItineraryGenerationScope,
        service: any ItineraryGenerationService?,
        repository: any ItineraryRepository?,
    ) {
        self.tripID = tripID; self.destinationID = destinationID; self.timeZoneID = timeZoneID; self
            .selectedDate = selectedDate
        self.scope = scope; self.service = service; self.repository = repository
        if let input = try? repository?.itineraryGenerationInput(
            tripID: tripID,
            destinationID: destinationID,
            timeZoneID: timeZoneID,
        ), input.places.isEmpty, input.days.allSatisfy(\.items.isEmpty) {
            placeSelection = .recommendedPlaces
        }
    }

    var canApply: Bool { state == .preview && proposal != nil && !isStale && repository != nil }
    func generate(language: String) {
        guard state != .loading, state != .applied else {
            return
        }
        guard let service
        else {
            state = .failed; errorMessage = L10n.text("AI itinerary generation is unavailable."); return
        }
        revision = UUID(); let id = revision
        let settings = ItineraryGenerationSettings(
            scope: scope,
            selectedDate: scope == .selectedDay ? selectedDate : nil,
            language: language,
            options: options,
            placeSelection: placeSelection,
        )
        proposal = nil; errorMessage = nil; isStale = false; state = .loading
        task = Task { [weak self, tripID, destinationID, timeZoneID] in
            do {
                let value = try await service.generate(
                    tripID: tripID,
                    destinationID: destinationID,
                    timeZoneID: timeZoneID,
                    settings: settings,
                )
                guard let self, revision == id, !Task.isCancelled else {
                    return
                }
                proposal = value; state = .preview; task = nil
                checkFreshness()
            } catch {
                guard let self, revision == id, !Task.isCancelled else {
                    return
                }
                state = error is CancellationError ? .idle : .failed
                errorMessage = error is CancellationError ? L10n
                    .text("Generation cancelled. You can retry manually.") : L10n.error(error)
                task = nil
            }
        }
    }

    func cancel() {
        revision = UUID(); task?.cancel(); task = nil
        if state != .applied {
            proposal = nil; state = .idle; errorMessage = nil; isStale = false
        }
    }

    func checkFreshness() {
        guard let proposal, state == .preview else {
            return
        }
        guard let repository else {
            isStale = true; errorMessage = L10n.text("Trip storage unavailable."); return
        }
        do { try repository.validateItineraryProposal(proposal) }
        catch {
            isStale = true; errorMessage = error is CancellationError ? L10n
                .text("The session has changed. Close this preview.") : L10n
                .text("The trip has changed. Generate and review a new plan.")
        }
    }

    func apply() -> Bool {
        guard canApply, let proposal, let repository else {
            return false
        }
        do { try repository.applyItineraryProposal(proposal); state = .applied; return true }
        catch { errorMessage = L10n.error(error); checkFreshness(); return false }
    }

    func badges(for itemID: UUID) -> [String] {
        let suggested = proposal?.days.flatMap(\.items).first { $0.id == itemID }?
            .isAISuggested == true ? [L10n.text("AI suggested")] : []
        return suggested + (proposal?.changes.filter { $0.activityID == itemID }.map { change in
            switch change.kind {
            case .added: L10n.text("Added")
            case .removed: L10n.text("Removed")
            case .moved: L10n.format(
                    "Moved from %@",
                    String(describing: change.fromDate.map { WeatherDisplay.date($0, weekday: false) } ?? "—"),
                )
            case .timeChanged: L10n.text("Time changed")
            case .reordered: L10n.text("Order changed")
            }
        } ?? [])
    }
}
