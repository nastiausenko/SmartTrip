import Foundation
import Observation

@MainActor
@Observable
final class ChecklistsViewModel {
    private(set) var trip: TripPlan?
    var errorMessage: String?
    private(set) var failedToLoad = false
    let tripID: UUID
    let repository: any TripRepository
    private let onChange: () -> Void

    init(tripID: UUID, repository: any TripRepository, onChange: @escaping () -> Void) {
        self.tripID = tripID; self.repository = repository; self.onChange = onChange
    }

    func load() {
        do {
            guard let trip = try repository.fetchTrip(id: tripID) else {
                throw TripRepositoryError.tripNotFound
            }
            self.trip = trip
            failedToLoad = false
            errorMessage = nil
        } catch { failedToLoad = true; errorMessage = L10n.error(error) }
    }

    func packingItemsAdded() { load(); onChange() }

    func save(_ checklist: Checklist) throws {
        try repository.saveChecklist(checklist, tripID: tripID)
        if var trip {
            if let index = trip.checklists
                .firstIndex(where: { $0.id == checklist.id })
            {
                trip.checklists[index] = checklist
            } else {
                trip.checklists.append(checklist)
            }
            self.trip = trip
        }
        load(); onChange()
    }

    @discardableResult
    func delete(_ checklist: Checklist) -> Bool {
        do {
            try repository.deleteChecklist(id: checklist.id, tripID: tripID)
            load(); onChange()
            return true
        } catch { errorMessage = L10n.error(error); return false }
    }

    func updateItem(_ item: ChecklistItem, checklistID: UUID) throws {
        guard var checklist = trip?.checklists.first(where: { $0.id == checklistID })
        else {
            throw ChecklistError.notFound
        }
        if let index = checklist.items.firstIndex(where: { $0.id == item.id }) {
            checklist.items[index] = item
        } else {
            checklist.items.append(item)
        }
        try save(checklist)
    }

    func changeItem(_ item: ChecklistItem, checklistID: UUID, change: (inout ChecklistItem) -> Void) {
        guard var updated = trip?.checklists.first(where: { $0.id == checklistID })?.items
            .first(where: { $0.id == item.id })
        else {
            return
        }
        change(&updated)
        do { try updateItem(updated, checklistID: checklistID) }
        catch { errorMessage = L10n.error(error) }
    }

    func removeItem(id: UUID, checklistID: UUID) {
        guard var checklist = trip?.checklists.first(where: { $0.id == checklistID }) else {
            return
        }
        checklist.items.removeAll { $0.id == id }
        do { try save(checklist) } catch { errorMessage = L10n.error(error) }
    }

    func toggleCategory(_ category: String, checklistID: UUID, filter: ChecklistFilter) {
        guard var checklist = trip?.checklists.first(where: { $0.id == checklistID }) else { return }
        let indices = checklist.items.indices.filter {
            checklist.items[$0].category == category && filter.includes(checklist.items[$0])
        }
        guard !indices.isEmpty else { return }
        let completed = !indices.allSatisfy { checklist.items[$0].isCompleted }
        for index in indices { checklist.items[index].isCompleted = completed }
        do { try save(checklist) } catch { errorMessage = L10n.error(error) }
    }

    func moveItem(id: UUID, by offset: Int, checklistID: UUID, filter: ChecklistFilter) {
        guard var checklist = trip?.checklists.first(where: { $0.id == checklistID }),
              let category = checklist.items.first(where: { $0.id == id })?.category
        else {
            return
        }
        let visible = checklist.items.filter { filter.includes($0) && $0.category == category }
        guard let position = visible.firstIndex(where: { $0.id == id }), visible.indices.contains(position + offset),
              let from = checklist.items.firstIndex(where: { $0.id == id }),
              let to = checklist.items.firstIndex(where: { $0.id == visible[position + offset].id })
        else {
            return
        }
        checklist.items.swapAt(from, to)
        do { try save(checklist) } catch { errorMessage = L10n.error(error) }
    }
}

extension Checklist {
    func visibleItems(_ filter: ChecklistFilter) -> [ChecklistItem] { items.filter { filter.includes($0) } }
}
