import Foundation

struct PlaceCandidate: Identifiable, Hashable {
    let id: UUID
    let name: String
    let address: String?
    let coordinate: GeographicCoordinate
    let category: PlaceCategory
    let providerPlaceID: String?
    var alternateProviderIDs: Set<String> = []
}

struct PlaceSearchQuery {
    var text: String = ""
    var categories: Set<PlaceCategory> = []
    var tags: Set<String> = []
    var center: GeographicCoordinate
    var radiusMeters: Double = 10_000
    var usesAutocomplete = true
}

@MainActor
protocol PlaceSearchService {
    func search(
        _ query: PlaceSearchQuery
    ) async throws -> [PlaceCandidate]
}
