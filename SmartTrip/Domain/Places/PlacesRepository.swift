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
        case .invalidDetails: L10n.text("Enter a valid place name and location.")
        case .destinationNotFound: L10n.text("This destination is no longer available.")
        case .placeNotFound: L10n.text("This place is no longer available.")
        case .identityConflict: L10n.text("This place belongs to another destination.")
        case .duplicatePlace: L10n.text("This place has already been saved.")
        }
    }
    
}
