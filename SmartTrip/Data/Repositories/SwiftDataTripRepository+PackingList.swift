import Foundation
import SwiftData

extension SwiftDataTripRepository {
    func appendPackingItems(
        _ items: [ChecklistItem], tripID: UUID, checklistID: UUID?, createIfMissing: Bool,
    ) throws -> PackingListAdditionResult {
        guard !items.isEmpty else {
            throw ChecklistError.invalidItem
        }
        let context = try makeContext()
        context.autosaveEnabled = false
        let trips = try context.fetch(FetchDescriptor<TripRecord>(predicate: #Predicate { $0.stableID == tripID }))
        guard let trip = trips.first else {
            throw TripRepositoryError.tripNotFound
        }
        guard trips.count == 1 else {
            throw TripRepositoryError.invalidStoredIdentity
        }
        let destinationIDs = Set(trip.destinations.compactMap(\.stableID))
        let records = try checklistRecords(tripID: tripID, in: context)
        let existing = records.first { $0.stableID == checklistID && $0.typeRawValue == ChecklistType.packing.rawValue }
            ?? records.first { $0.typeRawValue == ChecklistType.packing.rawValue }
        let plan = try PackingListAdditionPlan(
            items: items,
            existingNames: records.filter { $0.typeRawValue == ChecklistType.packing.rawValue }.flatMap(\.items).map(\.name),
            destinationIDs: destinationIDs,
        )
        guard existing != nil || createIfMissing else {
            throw PackingListAdditionError.packingListMissing
        }
        let additions = plan.items
        let record = existing ?? ChecklistRecord(
            id: UUID(),
            tripID: tripID,
            name: L10n.text("Packing list"),
            description: "",
            type: ChecklistType.packing.rawValue,
            sortIndex: records.count,
        )
        let result = PackingListAdditionResult(
            checklistID: record.stableID,
            addedCount: additions.count,
            skippedCount: plan.skippedCount,
        )
        guard !additions.isEmpty else {
            return result
        }
        let lastIndex = record.items.map(\.sortIndex).max() ?? -1
        guard lastIndex < Int.max - additions.count else {
            throw TripRepositoryError.invalidStoredIdentity
        }
        do {
            if existing == nil {
                context.insert(record)
            }
            // Append only: existing records, ordering and completion state remain untouched.
            record.items.append(contentsOf: additions.enumerated().map { ChecklistItemRecord(
                item: $0.element,
                sortIndex: lastIndex + 1 + $0.offset,
            ) })
            try context.save()
            return result
        } catch { context.rollback(); throw error }
    }
}
