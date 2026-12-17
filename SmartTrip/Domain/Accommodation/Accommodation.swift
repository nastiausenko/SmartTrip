import Foundation

struct Accommodation: Identifiable, Hashable, Codable {
    let id: UUID
    let destinationID: UUID
    var name: String
    var address: String
    var coordinate: GeographicCoordinate
    var providerPlaceID: String?

    init(
        id: UUID = UUID(),
        destinationID: UUID,
        name: String,
        address: String,
        coordinate: GeographicCoordinate,
        providerPlaceID: String? = nil,
    ) {
        self.id = id
        self.destinationID = destinationID
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.providerPlaceID = providerPlaceID
    }

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              coordinate.isValid
        else {
            throw AccommodationError.invalidDetails
        }
    }
}

@MainActor
protocol AccommodationRepository {
    func accommodation(tripID: UUID, destinationID: UUID) throws -> Accommodation?
    func saveAccommodation(_ accommodation: Accommodation, tripID: UUID) throws
    func deleteAccommodation(tripID: UUID, destinationID: UUID) throws
}

@MainActor
protocol AccommodationSearchService {
    func search(query: String, near coordinate: GeographicCoordinate) async throws -> [LocationCandidate]
}

enum AccommodationError: LocalizedError {
    case invalidDetails, destinationNotFound, identityConflict

    var errorDescription: String? {
        switch self {
        case .invalidDetails: L10n.text("Enter a name, address and valid accommodation location.")
        case .destinationNotFound: L10n.text("This destination is no longer available in this trip.")
        case .identityConflict: L10n.text("This accommodation belongs to another destination.")
        }
    }
}
