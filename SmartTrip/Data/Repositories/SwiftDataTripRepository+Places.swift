import Foundation
import SwiftData

extension SwiftDataTripRepository: PlacesRepository {
    
    func fetchPlaces(tripID: UUID, destinationID: UUID) throws -> [SavedPlace] {
        let context = try makeContext()
        let destination = try destinationRecord(tripID: tripID, destinationID: destinationID, in: context)
        
        return try destination.places.map {
            try PlaceRecordMapping.place(from: $0, destinationID: destinationID)
        }
    }
    
    func savePlace(_ place: SavedPlace, tripID: UUID) throws {
        try place.validate()
        let context = try makeContext()
        
        do {
            let destination = try destinationRecord(tripID: tripID, destinationID: place.destinationID, in: context)
            
            let id = place.id
            let matches = try context.fetch(
                FetchDescriptor<PlaceRecord>(
                    predicate: #Predicate { $0.stableID == id }
                )
            )
            
            guard matches.count <= 1 else {
                throw TripRepositoryError.invalidStoredIdentity
            }
            
            if let record = matches.first {
                guard destination.places.contains(where: {
                    $0.persistentModelID == record.persistentModelID
                }) else {
                    throw PlaceError.identityConflict
                }
                
                try validateDuplicate(place, in: destination)
                PlaceRecordMapping.update(record, from: place)
            } else {
                try validateDuplicate(place, in: destination)
                
                let record = PlaceRecordMapping.record(from: place)
                context.insert(record)
                destination.places.append(record)
            }
            
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
    
    func deletePlace(id: UUID, tripID: UUID, destinationID: UUID) throws {
        let context = try makeContext()
        
        do {
            let destination = try destinationRecord(tripID: tripID, destinationID: destinationID, in: context)
            
            let matches = destination.places.filter {
                $0.stableID == id
            }
            
            guard matches.count <= 1 else {
                throw TripRepositoryError.invalidStoredIdentity
            }
            
            guard let record = matches.first else {
                throw PlaceError.placeNotFound
            }
            
            try validateItineraryDeletion(tripID: tripID, destinationID: destinationID, placeID: id, context: context)
            destination.places.removeAll {
                $0.persistentModelID == record.persistentModelID
            }
            
            context.delete(record)
            if let trip = try fetchTrip(id: tripID) {
                try reconcileBudget(tripID: tripID, destinationIDs: Set(trip.destinations.map(\.id)), context: context, removedPlaceID: id)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
    
    private func validateDuplicate(_ place: SavedPlace, in destination: DestinationRecord) throws {
        guard let providerID = place.providerPlaceID,
              !providerID.isEmpty else {
            return
        }
        
        let duplicate = destination.places.contains {
            $0.stableID != place.id &&
            $0.providerPlaceID == providerID
        }
        
        guard !duplicate else {
            throw PlaceError.duplicatePlace
        }
    }
}
