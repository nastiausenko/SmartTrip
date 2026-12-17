import Foundation
import SwiftData

@Model final class BudgetRecord {
    var tripID: UUID
    var payload: Data
    init(tripID: UUID, payload: Data) { self.tripID = tripID; self.payload = payload }
}

enum TripSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)
    static var models: [any PersistentModel.Type] { TripSchemaV5.models + [BudgetRecord.self] }
}

extension SwiftDataTripRepository: BudgetRepository {
    func fetchBudget(tripID: UUID) throws -> BudgetState {
        let context = try makeContext()
        guard let trip = try fetchTrip(id: tripID) else {
            throw TripRepositoryError.tripNotFound
        }
        let records = try context.fetch(FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.tripID == tripID }))
        guard records.count <= 1 else {
            throw BudgetError.invalid
        }
        if let record = records.first {
            return try JSONDecoder().decode(BudgetState.self, from: record.payload)
        }
        var state = BudgetState()
        state.currency = trip.budgetCurrencyCode ?? "EUR"
        state.limit = trip.budgetAmount.flatMap { $0.isFinite && $0 >= 0 ? Decimal(string: String($0)) : nil }
        return state
    }

    func saveBudget(_ budget: BudgetState, tripID: UUID) throws {
        try budget.validate()
        let context = try makeContext()
        guard let trip = try fetchTrip(id: tripID) else {
            throw TripRepositoryError.tripNotFound
        }
        let old = try fetchBudget(tripID: tripID)
        if old.currency != budget.currency,
           !old.expenses.isEmpty || !old.destinationLimits.isEmpty
        {
            throw BudgetError.currencyLocked
        }
        let destinations = Set(trip.destinations.map(\.id))
        guard Set(budget.destinationLimits.keys).isSubset(of: destinations) else {
            throw BudgetError.invalid
        }
        let places = try fetchPlacesForBudget(tripID: tripID, trip: trip)
        for expense in budget.expenses {
            if let id = expense.destinationID, !destinations.contains(id) {
                throw BudgetError.invalid
            }
            if let id = expense.placeID,
               !places
                   .contains(where: { $0.id == id && $0.destinationID == expense.destinationID })
            {
                throw BudgetError.invalid
            }
        }
        do {
            let records = try context
                .fetch(FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.tripID == tripID }))
            let data = try JSONEncoder().encode(budget)
            if let record = records.first {
                record.payload = data
            } else {
                context.insert(BudgetRecord(tripID: tripID, payload: data))
            }
            let trips = try context.fetch(FetchDescriptor<TripRecord>(predicate: #Predicate { $0.stableID == tripID }))
            trips.first?.budgetAmount = budget.limit.map { NSDecimalNumber(decimal: $0).doubleValue }
            trips.first?.budgetCurrencyCode = budget.currency
            try context.save()
        } catch { context.rollback(); throw error }
    }

    private func fetchPlacesForBudget(tripID: UUID, trip: TripPlan) throws -> [SavedPlace] {
        try trip.destinations.flatMap { try fetchPlaces(tripID: tripID, destinationID: $0.id) }
    }
}

extension SwiftDataTripRepository {
    func reconcileBudget(
        tripID: UUID,
        destinationIDs: Set<UUID>,
        context: ModelContext,
        removedPlaceID: UUID? = nil,
    ) throws {
        let records = try context.fetch(FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.tripID == tripID }))
        for record in records {
            var state = try JSONDecoder().decode(BudgetState.self, from: record.payload)
            state.destinationLimits = state.destinationLimits.filter { destinationIDs.contains($0.key) }
            for index in state.expenses.indices {
                if let id = state.expenses[index].destinationID, !destinationIDs.contains(id) {
                    state.expenses[index].destinationID = nil; state.expenses[index].placeID = nil
                }
                if state.expenses[index].placeID == removedPlaceID {
                    state.expenses[index].placeID = nil
                }
            }
            record.payload = try JSONEncoder().encode(state)
        }
    }
}
