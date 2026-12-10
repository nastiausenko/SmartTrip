import Foundation
import Observation

@MainActor
@Observable
final class PackingListGenerationViewModel: Identifiable {
    enum State: Equatable {
        case idle, loading, success, failure(String)
    }

    let id = UUID()
    let trip: TripPlan
    let scope: PackingListScope
    private(set) var contextTrip: TripPlan?
    private(set) var currentDestinations: [DestinationPlan]
    private(set) var invalidDestinationItemIDs: Set<UUID> = []
    private(set) var saveResult: PackingListAdditionResult?
    private(set) var saveError: String?
    private(set) var isSaving = false
    var needsCreationConfirmation = false
    var targetChecklistID: UUID?
    @ObservationIgnored private let repository: any TripRepository?
    @ObservationIgnored private let itineraryRepository: (any ItineraryRepository)?
    private(set) var state: State = .idle
    private(set) var draft: Checklist?
    private(set) var selectedItemIDs: Set<UUID> = []
    var activities: Set<PackingActivity> = []
    private var draftActivities: Set<PackingActivity> = []
    @ObservationIgnored private let service: any PackingListGenerationService?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var requestID = UUID()

    init(trip: TripPlan, service: any PackingListGenerationService?, repository: any TripRepository? = nil,
         scope: PackingListScope = .trip, itineraryRepository: (any ItineraryRepository)? = nil) {
        self.repository = repository
        self.scope = scope
        self.itineraryRepository = itineraryRepository
        let context = try? scope.context(for: trip)
        contextTrip = context
        currentDestinations = context?.destinations ?? []
        self.trip = trip
        self.service = service
    }

    var isLoading: Bool { state == .loading }
    var hasChangedActivities: Bool { draft != nil && activities != draftActivities }
    var categories: [String] {
        (draft?.items ?? []).reduce(into: []) {
            if !$0.contains($1.category) {
                $0.append($1.category)
            }
        }
    }

    func generate(language: String, calendar: Calendar) {
        guard !isLoading, !isSaving else {
            return
        }
        guard let service
        else {
            state = .failure(PackingListGenerationError.notConfigured.localizedDescription); return
        }
        let current: TripPlan
        let planned: [UUID: [String]]
        do {
            if let repository {
                guard let saved = try repository.fetchTrip(id: trip.id) else { throw TripRepositoryError.tripNotFound }
                current = saved
            } else {
                current = trip
            }
            let context = try scope.context(for: current)
            contextTrip = context
            currentDestinations = context.destinations
            planned = try plannedActivities(for: context)
        } catch {
            state = .failure(L10n.error(error))
            return
        }
        let id = UUID()
        requestID = id
        state = .loading
        let selectedActivities = PackingActivity.allCases.filter(activities.contains)
        let scope = scope
        task = Task { [weak self] in
            do {
                var draft = try await service.generate(
                    for: current,
                    scope: scope,
                    plannedActivities: planned,
                    language: language,
                    activities: selectedActivities,
                    calendar: calendar,
                )
                guard let self, requestID == id, !Task.isCancelled else {
                    return
                }
                var names = Set(scope.existingItems(in: current).map { normalizedChecklistItemName($0.name) })
                draft.items.removeAll { !names.insert(normalizedChecklistItemName($0.name)).inserted }
                saveResult = nil
                saveError = nil
                invalidDestinationItemIDs = []
                draftActivities = Set(selectedActivities)
                self.draft = draft
                selectedItemIDs = Set(draft.items.map(\.id))
                state = .success
                task = nil
            } catch {
                guard let self, requestID == id, !Task.isCancelled else {
                    return
                }
                state = error is CancellationError ? .idle : .failure(L10n.error(error))
                task = nil
            }
        }
    }

    func cancel() {
        guard isLoading else {
            return
        }
        requestID = UUID()
        task?.cancel()
        task = nil
        state = draft == nil ? .idle : .success
    }

    func toggleItem(_ id: UUID) {
        guard draft?.items.contains(where: { $0.id == id }) == true else {
            return
        }
        if !selectedItemIDs.insert(id).inserted {
            selectedItemIDs.remove(id)
        }
    }

    var canAddSelectedItems: Bool {
        !isLoading && !isSaving && saveResult == nil && !selectedItemIDs.isEmpty &&
            invalidDestinationItemIDs.isDisjoint(with: selectedItemIDs)
    }

    func refreshDestinations() {
        guard let repository else {
            return
        }
        do {
            guard let current = try repository.fetchTrip(id: trip.id) else {
                throw TripRepositoryError.tripNotFound
            }
            currentDestinations = try scope.context(for: current).destinations
            updateInvalidDestinations()
        } catch {
            currentDestinations = []
            updateInvalidDestinations()
            saveError = L10n.error(error)
        }
    }

    private func plannedActivities(for context: TripPlan) throws -> [UUID: [String]] {
        guard let itineraryRepository else { return [:] }
        var result: [UUID: [String]] = [:]
        for destination in context.destinations {
            let days = try itineraryRepository.itineraryDays(tripID: trip.id, destinationID: destination.id)
            var names: Set<String> = []
            var activities: [String] = []
            for day in days.sorted(by: { $0.date < $1.date }) {
                guard try ItineraryCalendar(timeZoneID: day.timeZoneID).contains(day.date, destination: destination) else { continue }
                for item in day.items {
                    let name = String(item.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
                    let key = normalizedChecklistItemName(name)
                    guard !key.isEmpty, name.utf16.count <= 100,
                          !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                          names.insert(key).inserted else { continue }
                    if activities.count < 60 { activities.append(name) }
                }
            }
            result[destination.id] = activities
        }
        return result
    }

    func updateDraftItem(_ item: ChecklistItem) throws {
        let ids = Set(currentDestinations.map(\.id))
        guard item.isGeneral ? item.destinationIDs.isEmpty :
            !item.destinationIDs.isEmpty && Set(item.destinationIDs).isSubset(of: ids) && Set(item.destinationIDs)
            .count == item.destinationIDs.count
        else {
            throw ChecklistError.invalidScope
        }
        guard let index = draft?.items.firstIndex(where: { $0.id == item.id }) else {
            throw ChecklistError.notFound
        }
        var item = item
        item.isCompleted = false
        draft?.items[index] = item
        updateInvalidDestinations()
        saveError = nil
    }

    func addSelectedItems(createIfMissing: Bool = false) {
        guard !isSaving, !isLoading, saveResult == nil, !selectedItemIDs.isEmpty, let draft else {
            return
        }
        guard let repository else {
            saveError = L10n.text("Couldn't access the trip storage."); return
        }
        isSaving = true
        saveError = nil
        needsCreationConfirmation = false
        defer { isSaving = false }
        do {
            guard let current = try repository.fetchTrip(id: trip.id) else {
                throw TripRepositoryError.tripNotFound
            }
            currentDestinations = try scope.context(for: current).destinations
            updateInvalidDestinations()
            guard invalidDestinationItemIDs.isDisjoint(with: selectedItemIDs) else {
                throw PackingListAdditionError
                    .invalidDestinations(invalidDestinationItemIDs.intersection(selectedItemIDs))
            }
            let result = try repository.appendPackingItems(
                draft.items.filter { selectedItemIDs.contains($0.id) },
                tripID: trip.id,
                checklistID: targetChecklistID,
                createIfMissing: createIfMissing,
            )
            saveResult = result
        } catch PackingListAdditionError.packingListMissing {
            needsCreationConfirmation = true
        } catch let PackingListAdditionError.invalidDestinations(ids) {
            invalidDestinationItemIDs.formUnion(ids)
            saveError = PackingListAdditionError.invalidDestinations(ids).localizedDescription
        } catch { saveError = L10n.error(error) }
    }

    private func updateInvalidDestinations() {
        let ids = Set(currentDestinations.map(\.id))
        invalidDestinationItemIDs = Set((draft?.items ?? []).filter { item in
            item.isGeneral ? !item.destinationIDs.isEmpty :
                item.destinationIDs.isEmpty || !Set(item.destinationIDs).isSubset(of: ids) || Set(item.destinationIDs)
                .count != item.destinationIDs.count
        }.map(\.id))
    }

    func selectAll() { selectedItemIDs = Set(draft?.items.map(\.id) ?? []) }
    func deselectAll() { selectedItemIDs = [] }
}
