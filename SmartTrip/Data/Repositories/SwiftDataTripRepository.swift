import Foundation
import SwiftData

@MainActor
final class SwiftDataTripRepository: TripRepository {
    private(set) var isActive = true
    let itineraryGenerationScopeID = UUID()
    var destinationPhotos: DestinationPhotoPrefetcher?
    let container: ModelContainer

    func invalidate() { isActive = false; destinationPhotos?.invalidate() }

    init(container: ModelContainer) {
        self.container = container
    }

    func fetchTrips() throws -> [TripPlan] {
        let context = try makeContext()
        return try context.fetch(FetchDescriptor<TripRecord>())
            .map { try plan(from: $0, in: context) }
            .sorted {
                let lhs = $0.startDate ?? .distantFuture
                let rhs = $1.startDate ?? .distantFuture
                return lhs == rhs ? $0.id.uuidString < $1.id.uuidString : lhs < rhs
            }
    }

    func fetchTrip(id: UUID) throws -> TripPlan? {
        let context = try makeContext()
        return try record(id: id, in: context).map { try plan(from: $0, in: context) }
    }

    func save(_ trip: TripPlan) throws {
        try trip.validate()
        let context = try makeContext()
        do {
            let storedTrip = try record(id: trip.id, in: context)
            let record = storedTrip ?? TripRecord(
                id: trip.id, name: trip.name, tripDescription: trip.tripDescription,
                travelersCount: trip.travelersCount,
            )
            let allDestinations = try context.fetch(FetchDescriptor<DestinationRecord>())
            let oldDestinations = record.destinations
            let previousDestinations = try oldDestinations.map { try TripRecordMapping.destination(from: $0) }
            let incomingIDs = Set(trip.destinations.map(\.id))
            let removedIDs = Set(previousDestinations.map(\.id)).subtracting(incomingIDs)
            if !removedIDs.isEmpty {
                let tripID = trip.id
                let days = try context.fetch(FetchDescriptor<ItineraryDayRecord>(predicate: #Predicate {
                    $0.tripID == tripID
                }))
                for day in days where removedIDs.contains(day.destinationID) {
                    context.delete(day)
                }
            }
            var destinations: [DestinationRecord] = []

            for (index, destination) in trip.destinations.enumerated() {
                let matches = oldDestinations.filter { $0.stableID == destination.id }
                guard matches.count <= 1 else {
                    throw TripRepositoryError.invalidStoredIdentity
                }
                let storedDestination: DestinationRecord
                if let existing = matches.first {
                    storedDestination = existing
                } else {
                    guard !allDestinations.contains(where: { $0.stableID == destination.id }) else {
                        throw TripRepositoryError.destinationBelongsToAnotherTrip
                    }
                    storedDestination = DestinationRecord(id: destination.id, name: destination.name)
                }
                storedDestination.name = destination.name.trimmingCharacters(in: .whitespacesAndNewlines)
                storedDestination.country = destination.country
                storedDestination.arrivalDate = destination.arrivalDate
                storedDestination.departureDate = destination.departureDate
                storedDestination.coverAssetName = destination.coverAssetName
                storedDestination.latitude = destination.coordinate?.latitude
                storedDestination.longitude = destination.coordinate?.longitude
                storedDestination.sortIndex = index
                destinations.append(storedDestination)
            }

            if storedTrip != nil,
               record.budgetAmount != trip.budgetAmount || record.budgetCurrencyCode != trip.budgetCurrencyCode
            {
                let budgetTripID = trip.id
                let budgetRecords = try context
                    .fetch(FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.tripID == budgetTripID }))
                for budgetRecord in budgetRecords {
                    var state = try JSONDecoder().decode(BudgetState.self, from: budgetRecord.payload)
                    let currency = trip.budgetCurrencyCode ?? state.currency
                    if state.currency != currency,
                       !state.expenses.isEmpty || !state.destinationLimits.isEmpty
                    {
                        throw BudgetError.currencyLocked
                    }
                    state.currency = currency
                    state.limit = trip.budgetAmount.flatMap { Decimal(string: String($0)) }
                    try state.validate()
                    budgetRecord.payload = try JSONEncoder().encode(state)
                }
            }
            record.name = trip.name.trimmingCharacters(in: .whitespacesAndNewlines)
            record.tripDescription = trip.tripDescription
            record.startDate = trip.startDate
            record.endDate = trip.endDate
            record.travelersCount = trip.travelersCount
            record.coverAssetName = trip.coverAssetName
            record.coverPhotoData = trip.coverPhotoData
            record.budgetAmount = trip.budgetAmount
            record.budgetCurrencyCode = trip.budgetCurrencyCode
            record.destinations = destinations
            if storedTrip == nil {
                context.insert(record)
                // Insert defaults only on creation, in the same transaction as the trip.
                for (index, checklist) in Checklist.defaultsForNewTrip().enumerated() {
                    let record = ChecklistRecord(
                        id: checklist.id, tripID: trip.id, name: checklist.name,
                        description: checklist.description, type: checklist.type.rawValue, sortIndex: index,
                    )
                    record.items = checklist.items.enumerated().map { ChecklistItemRecord(
                        item: $0.element,
                        sortIndex: $0.offset,
                    ) }
                    context.insert(record)
                }
            }

            // Reuse retained stops so their places and the trip's notes survive an edit.
            let retainedIDs = Set(trip.destinations.map(\.id))
            for destination in oldDestinations {
                guard let id = destination.stableID else {
                    throw TripRepositoryError.invalidStoredIdentity
                }
                if !retainedIDs.contains(id) {
                    context.delete(destination)
                }
            }
            for checklist in try checklistRecords(tripID: trip.id, in: context) {
                var removedItems: [ChecklistItemRecord] = []
                for item in checklist.items where !item.isGeneral {
                    let remainingIDs = item.destinationIDs.filter { retainedIDs.contains($0) }
                    guard remainingIDs != item.destinationIDs else { continue }
                    if remainingIDs.isEmpty {
                        removedItems.append(item)
                    } else {
                        item.destinationIDs = remainingIDs
                    }
                }
                if !removedItems.isEmpty {
                    let removedItemIDs = Set(removedItems.map(\.stableID))
                    checklist.items.removeAll { removedItemIDs.contains($0.stableID) }
                    for item in removedItems {
                        context.delete(item)
                    }
                }
            }
            try reconcileBudget(tripID: trip.id, destinationIDs: Set(trip.destinations.map(\.id)), context: context)
            try context.save()
            destinationPhotos?.saved(trip, previous: previousDestinations)
        } catch {
            context.rollback()
            throw error
        }
    }

    func deleteTrip(id: UUID) throws {
        let context = try makeContext()
        guard let trip = try record(id: id, in: context) else {
            throw TripRepositoryError.tripNotFound
        }
        do {
            for day in try context
                .fetch(FetchDescriptor<ItineraryDayRecord>(predicate: #Predicate { $0.tripID == id }))
            {
                context.delete(day)
            }
            for checklist in try checklistRecords(tripID: id, in: context) {
                context.delete(checklist)
            }
            for budget in try context
                .fetch(FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.tripID == id }))
            {
                context.delete(budget)
            }
            context.delete(trip)
            try context.save()
            destinationPhotos?.deleted(id)
        } catch {
            context.rollback()
            throw error
        }
    }

    func destinationRecord(tripID: UUID, destinationID: UUID, in context: ModelContext) throws -> DestinationRecord {
        guard let trip = try record(id: tripID, in: context) else {
            throw TripRepositoryError.tripNotFound
        }

        let matches = trip.destinations.filter {
            $0.stableID == destinationID
        }

        guard matches.count <= 1 else {
            throw TripRepositoryError.invalidStoredIdentity
        }

        guard let destination = matches.first else {
            throw TripRepositoryError.destinationNotFound
        }

        return destination
    }

    func makeContext() throws -> ModelContext {
        guard isActive else {
            throw CancellationError()
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private func record(id: UUID, in context: ModelContext) throws -> TripRecord? {
        var descriptor = FetchDescriptor<TripRecord>(predicate: #Predicate { $0.stableID == id })
        descriptor.fetchLimit = 2
        let records = try context.fetch(descriptor)
        guard records.count <= 1 else {
            throw TripRepositoryError.invalidStoredIdentity
        }
        return records.first
    }
}
