import Foundation
import SwiftData

extension SwiftDataTripRepository: AccommodationRepository {
    func accommodation(tripID: UUID, destinationID: UUID) throws -> Accommodation? {
        let context = try makeContext()
        let destination = try destinationRecord(tripID: tripID, destinationID: destinationID, in: context)
        guard let record = destination.accommodation else {
            return nil
        }
        let result = Accommodation(
            id: record.id,
            destinationID: destinationID,
            name: record.name,
            address: record.address,
            coordinate: GeographicCoordinate(
                latitude: record.latitude,
                longitude: record.longitude,
            ),
            providerPlaceID: record.providerPlaceID,
        )
        try result.validate()
        return result
    }

    func saveAccommodation(_ accommodation: Accommodation, tripID: UUID) throws {
        try accommodation.validate()
        let context = try makeContext()
        do {
            let destination = try destinationRecord(
                tripID: tripID,
                destinationID: accommodation.destinationID,
                in: context,
            )
            let id = accommodation.id
            let matches = try context.fetch(FetchDescriptor<AccommodationRecord>(predicate: #Predicate { $0.id == id }))
            guard matches.allSatisfy({ $0.persistentModelID == destination.accommodation?.persistentModelID }),
                  matches.count <= 1
            else {
                throw AccommodationError.identityConflict
            }
            // Reuse the owned record so editing never creates a second accommodation.
            if let record = destination.accommodation {
                guard record.id == id else {
                    throw AccommodationError.identityConflict
                }
                record.name = accommodation.name.trimmingCharacters(in: .whitespacesAndNewlines)
                record.address = accommodation.address.trimmingCharacters(in: .whitespacesAndNewlines)
                record.latitude = accommodation.coordinate.latitude
                record.longitude = accommodation.coordinate.longitude
                record.providerPlaceID = accommodation.providerPlaceID
            } else {
                var normalized = accommodation
                normalized.name = accommodation.name.trimmingCharacters(in: .whitespacesAndNewlines)
                normalized.address = accommodation.address.trimmingCharacters(in: .whitespacesAndNewlines)
                let record = AccommodationRecord(normalized)
                context.insert(record)
                destination.accommodation = record
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func deleteAccommodation(tripID: UUID, destinationID: UUID) throws {
        let context = try makeContext()
        do {
            let destination = try destinationRecord(tripID: tripID, destinationID: destinationID, in: context)
            if let record = destination.accommodation {
                destination.accommodation = nil
                context.delete(record)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

//    private func accommodationDestination(tripID: UUID, destinationID: UUID, context: ModelContext) throws ->
//    DestinationRecord {
//        let trips = try context.fetch(FetchDescriptor<TripRecord>(predicate: #Predicate { $0.stableID == tripID }))
//        guard trips.count == 1, let trip = trips.first else { throw TripRepositoryError.tripNotFound }
//        let matches = trip.destinations.filter { $0.stableID == destinationID }
//        guard matches.count == 1, let destination = matches.first else { throw AccommodationError.destinationNotFound
//        }
//        return destination
//    }
}
