import Foundation

struct SavedPlace: Identifiable, Hashable, Codable {
    let id: UUID
    let destinationID: UUID

    var name: String
    var address: String?
    var coordinate: GeographicCoordinate
    var category: PlaceCategory
    var priority: PlacePriority
    var tags: [String]
    var providerPlaceID: String?

    init(
        id: UUID = UUID(),
        destinationID: UUID,
        name: String,
        address: String? = nil,
        coordinate: GeographicCoordinate,
        category: PlaceCategory = .other,
        priority: PlacePriority = .wantToVisit,
        tags: [String] = [],
        providerPlaceID: String? = nil,
    ) {
        self.id = id
        self.destinationID = destinationID
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.category = category
        self.priority = priority
        self.tags = tags
        self.providerPlaceID = providerPlaceID
    }

    func validate() throws {
        guard !name.trimmingCharacters(
                  in: .whitespacesAndNewlines,
              ).isEmpty,
              coordinate.isValid
        else {
            throw PlaceError.invalidDetails
        }
    }
}
