import Foundation
import SwiftData

@Model final class ItineraryDayRecord {
    var tripID: UUID
    var destinationID: UUID
    var date: String
    var payload: Data
    init(tripID: UUID, day: ItineraryDay) throws {
        self.tripID = tripID; destinationID = day.destinationID; date = day.date; payload = try JSONEncoder()
            .encode(day)
    }
}

enum TripSchemaV7: VersionedSchema {
    static let versionIdentifier = Schema.Version(7, 0, 0)
    static var models: [any PersistentModel.Type] { TripSchemaV6.models + [ItineraryDayRecord.self] }
}

extension SwiftDataTripRepository: ItineraryRepository {
    func itineraryDays(tripID: UUID, destinationID: UUID) throws -> [ItineraryDay] {
        let context = try makeContext()
        _ = try destinationRecord(tripID: tripID, destinationID: destinationID, in: context)
        return try context
            .fetch(FetchDescriptor<ItineraryDayRecord>(predicate: #Predicate {
                $0.tripID == tripID && $0.destinationID == destinationID
            })).map { try JSONDecoder().decode(
                ItineraryDay.self,
                from: $0.payload,
            ) }.sorted { $0.date < $1.date }
    }

    func saveItineraryDay(_ day: ItineraryDay, tripID: UUID) throws {
        let context = try makeContext()
        do { try storeDay(day, tripID: tripID, context: context); try context.save() }
        catch { context.rollback(); throw error }
    }

    func moveItineraryItem(id: UUID, from: ItineraryDay, to: ItineraryDay, index: Int, tripID: UUID) throws {
        guard from.destinationID == to.destinationID else {
            throw ItineraryError.invalid
        }
        let days = try itineraryDays(tripID: tripID, destinationID: from.destinationID)
        guard var source = days.first(where: { $0.date == from.date }),
              let item = source.items.first(where: { $0.id == id })
        else {
            throw ItineraryError.invalid
        }
        source.items.removeAll { $0.id == id }
        var target = from.date == to.date ? source : days.first(where: { $0.date == to.date }) ?? ItineraryDay(
            destinationID: to.destinationID,
            date: to.date,
            timeZoneID: to.timeZoneID,
        )
        target.items.insert(item, at: min(max(index, 0), target.items.count))
        let context = try makeContext()
        do {
            if from.date != to.date {
                try storeDay(source, tripID: tripID, context: context)
            }
            try storeDay(target, tripID: tripID, context: context)
            try context.save()
        } catch { context.rollback(); throw error }
    }

    private func storeDay(_ value: ItineraryDay, tripID: UUID, context: ModelContext) throws {
        var day = value
        let destination = try destinationRecord(tripID: tripID, destinationID: day.destinationID, in: context)
        let calendar = ItineraryCalendar(timeZoneID: day.timeZoneID)
        try calendar.validate(day.date)
        let destinationID = day.destinationID
        let records = try context
            .fetch(FetchDescriptor<ItineraryDayRecord>(predicate: #Predicate {
                $0.tripID == tripID && $0.destinationID == destinationID
            }))
        guard records.filter({ $0.date == day.date }).count <= 1,
              Set(day.items.map(\.id)).count == day.items.count
        else {
            throw ItineraryError.invalid
        }
        let plan = DestinationPlan(
            name: destination.name,
            arrivalDate: destination.arrivalDate,
            departureDate: destination.departureDate,
        )
        if !records.contains(where: { $0.date == day.date }),
           try !calendar.contains(day.date, destination: plan)
        {
            throw ItineraryError.outOfRange
        }
        for record in records where record.date != day.date {
            let existing = try JSONDecoder().decode(ItineraryDay.self, from: record.payload)
            guard existing.timeZoneID == day.timeZoneID,
                  Set(existing.items.map(\.id)).isDisjoint(with: day.items.map(\.id))
            else {
                throw ItineraryError.invalid
            }
        }
        for (index, item) in day.items.enumerated() {
            try item.validate()
            if let placeID = item.savedPlaceID,
               !destination.places.contains(where: { $0.stableID == placeID })
            {
                throw ItineraryError.invalid
            }
            day.items[index].sortIndex = index
        }
        if let existing = records.first(where: { $0.date == day.date }) {
            let previous = try JSONDecoder().decode(ItineraryDay.self, from: existing.payload)
            guard previous.timeZoneID == day.timeZoneID else {
                throw ItineraryError.invalid
            }
            if day.isEmpty {
                context.delete(existing)
            } else {
                existing.payload = try JSONEncoder().encode(day)
            }
        } else if !day.isEmpty {
            try context.insert(ItineraryDayRecord(tripID: tripID, day: day))
        }
    }

    func validateItineraryDeletion(
        tripID: UUID,
        destinationID: UUID? = nil,
        placeID: UUID? = nil,
        context: ModelContext,
    ) throws {
        let records = try context
            .fetch(FetchDescriptor<ItineraryDayRecord>(predicate: #Predicate { $0.tripID == tripID }))
        for record in records where destinationID == nil || record.destinationID == destinationID {
            let day = try JSONDecoder().decode(ItineraryDay.self, from: record.payload)
            if let placeID {
                if day.items.contains(where: { $0.savedPlaceID == placeID }) {
                    throw ItineraryError.referencedData
                }
            } else if !day.isEmpty {
                throw ItineraryError.referencedData
            }
        }
    }
}

extension SwiftDataTripRepository {
    func itineraryGenerationInput(
        tripID: UUID,
        destinationID: UUID,
        timeZoneID: String,
    ) throws -> ItineraryGenerationInput {
        _ = try makeContext()
        guard let trip = try fetchTrip(id: tripID),
              let destination = trip.destinations.first(where: { $0.id == destinationID })
        else {
            throw ItineraryGenerationError.invalidContext
        }
        return try ItineraryGenerationInput(
            repositoryScopeID: itineraryGenerationScopeID,
            tripID: tripID,
            destination: destination,
            tripStartDate: trip.startDate,
            tripEndDate: trip.endDate,
            places: fetchPlaces(tripID: tripID, destinationID: destinationID),
            days: itineraryDays(tripID: tripID, destinationID: destinationID),
            accommodation: accommodation(tripID: tripID, destinationID: destinationID),
            timeZoneID: timeZoneID,
        )
    }

    private func currentContext(for proposal: ItineraryProposal) throws -> PreparedItineraryContext {
        try Task.checkCancellation()
        _ = try makeContext()
        let current = try itineraryGenerationInput(
            tripID: proposal.input.tripID,
            destinationID: proposal.input.destination.id,
            timeZoneID: proposal.input.timeZoneID,
        )
        let prepared = try ItineraryContextBuilder().prepare(
            current,
            settings: proposal.settings,
            recommendations: proposal.recommendedPlaces,
        )
        guard prepared.fingerprint == proposal.fingerprint else {
            throw ItineraryGenerationError.staleProposal
        }
        return prepared
    }

    func validateItineraryProposal(_ proposal: ItineraryProposal) throws { _ = try currentContext(for: proposal) }
    func applyItineraryProposal(_ proposal: ItineraryProposal) throws {
        let prepared = try currentContext(for: proposal)
        let current = prepared.input
        let context = try makeContext()
        let originalIDs = Set(current.days.filter { prepared.targetDates.contains($0.date) }.flatMap(\.items).map(\.id))
        var newIDs: [String: UUID] = [:]
        for day in proposal
            .days
        {
            for item in day.items
                where !originalIDs.contains(item.id)
            {
                newIDs["\(day.date):\(item.sortIndex)"] = item.id
            }
        }
        let verified = try ItineraryProposalValidator().proposal(
            data: proposal.responseData,
            context: prepared,
            newIDs: newIDs,
        )
        guard verified.days == proposal.days else {
            throw ItineraryGenerationError.invalidResponse
        }
        let tripID = current.tripID, destinationID = current.destination.id
        do {
            let records = try context
                .fetch(FetchDescriptor<ItineraryDayRecord>(predicate: #Predicate {
                    $0.tripID == tripID && $0.destinationID == destinationID
                }))
            // Clear only in-scope item arrays in this transaction, avoiding transient cross-day identity conflicts.
            for record in records where prepared.targetDates.contains(record.date) {
                var day = try JSONDecoder().decode(ItineraryDay.self, from: record.payload)
                day.items = []; record.payload = try JSONEncoder().encode(day)
            }
            for day in verified.days {
                try storeDay(day, tripID: tripID, context: context)
            }
            try Task.checkCancellation()
            try context.save()
        } catch { context.rollback(); throw error }
    }
}
