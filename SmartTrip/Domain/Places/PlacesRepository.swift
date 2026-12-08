import Foundation

@MainActor
protocol PlacesRepository {
    func fetchPlaces(tripID: UUID, destinationID: UUID) throws -> [SavedPlace]
    func savePlace(_ place: SavedPlace, tripID: UUID) throws
    func deletePlace(id: UUID, tripID: UUID, destinationID: UUID) throws
}

enum PlaceError: LocalizedError {
    case invalidDetails
    case destinationNotFound
    case placeNotFound
    case identityConflict
    case duplicatePlace
    
    var errorDescription: String? {
        switch self {
        case .invalidDetails: "Enter a valid place name and location."
        case .destinationNotFound: "This destination is no longer available."
        case .placeNotFound: "This place is no longer available."
        case .identityConflict: "This place belongs to another destination."
        case .duplicatePlace: "This place has already been saved."
        }
    }
    
}
