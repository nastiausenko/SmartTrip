import Foundation
import SwiftData

extension SwiftDataTripRepository {
    func checklistRecords(tripID: UUID, in context: ModelContext) throws -> [ChecklistRecord] {
        try context.fetch(FetchDescriptor<ChecklistRecord>(predicate: #Predicate { $0.tripID == tripID }))
            .sorted { $0.sortIndex < $1.sortIndex }
    }

    func plan(from record: TripRecord, in context: ModelContext) throws -> TripPlan {
        var trip = try TripRecordMapping.plan(from: record)
        trip.checklists = try checklistRecords(tripID: trip.id, in: context).map { record in
            var checklist = Checklist(
                id: record.stableID,
                name: record.name,
                description: record.checklistDescription,
                type: ChecklistType(rawValue: record.typeRawValue) ?? .custom,
            )
            checklist.items = record.items.sorted { $0.sortIndex < $1.sortIndex }.map {
                ChecklistItem(
                    id: $0.stableID,
                    name: $0.name,
                    category: $0.category,
                    quantity: $0.quantity,
                    note: $0.note,
                    isCompleted: $0.isCompleted,
                    isGeneral: $0.isGeneral,
                    destinationIDs: $0.destinationIDs,
                )
            }
            return checklist
        }
        return trip
    }

    func saveChecklist(_ checklist: Checklist, tripID: UUID) throws {
        let context = try makeContext()
        context.autosaveEnabled = false
        guard let trip = try context.fetch(FetchDescriptor<TripRecord>(predicate: #Predicate { $0.stableID == tripID }))
            .first
        else {
            throw TripRepositoryError.tripNotFound
        }
        try checklist.validate(destinationIDs: Set(trip.destinations.compactMap(\.stableID)))
        let id = checklist.id
        let matches = try context.fetch(FetchDescriptor<ChecklistRecord>(predicate: #Predicate { $0.stableID == id }))
        guard matches.allSatisfy({ $0.tripID == tripID }) else {
            throw ChecklistError.invalidScope
        }
        do {
            let existing = matches.first
            guard existing?.typeRawValue != ChecklistType.packing.rawValue || checklist.type == .packing else {
                throw ChecklistError.packingTypeLocked
            }
            let count = try checklistRecords(tripID: tripID, in: context).count
            let record = existing ?? ChecklistRecord(
                id: id,
                tripID: tripID,
                name: checklist.name,
                description: checklist.description,
                type: checklist.type.rawValue,
                sortIndex: count,
            )
            record.name = checklist.name.trimmingCharacters(in: .whitespacesAndNewlines)
            record.checklistDescription = checklist.description
            record.typeRawValue = checklist.type.rawValue
            let oldItems = record.items
            let incomingIDs = Set(checklist.items.map(\.id))
            let foreignItems = try context.fetch(FetchDescriptor<ChecklistItemRecord>()).filter { stored in
                incomingIDs.contains(stored.stableID) && !oldItems.contains(where: { $0 === stored })
            }
            // Item identifiers must not be shared across independent checklists.
            let oldIDs = Set(oldItems.map(\.stableID))
            guard foreignItems.allSatisfy({ oldIDs.contains($0.stableID) }) else {
                throw ChecklistError.duplicateItems
            }
            record.items = checklist.items.enumerated().map { index, item in
                let stored = oldItems.first { $0.stableID == item.id } ?? ChecklistItemRecord(
                    item: item,
                    sortIndex: index,
                )
                stored.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines); stored.category = item.category
                    .trimmingCharacters(in: .whitespacesAndNewlines); stored.quantity = item.quantity
                stored.note = item.note; stored.isCompleted = item.isCompleted; stored.isGeneral = item.isGeneral
                stored.destinationIDs = item.destinationIDs; stored.sortIndex = index
                return stored
            }
            if existing == nil {
                context.insert(record)
            }
            for item in oldItems where !incomingIDs.contains(item.stableID) {
                context.delete(item)
            }
            try context.save()
        } catch { context.rollback(); throw error }
    }

    func deleteChecklist(id: UUID, tripID: UUID) throws {
        let context = try makeContext()
        context.autosaveEnabled = false
        guard let record = try checklistRecords(tripID: tripID, in: context).first(where: { $0.stableID == id }) else {
            throw ChecklistError.notFound
        }
        do {
            if record.typeRawValue == ChecklistType.packing.rawValue {
                let items = record.items
                record.items = []
                for item in items { context.delete(item) }
            } else {
                context.delete(record)
            }
            try context.save()
        } catch { context.rollback(); throw error }
    }
}
