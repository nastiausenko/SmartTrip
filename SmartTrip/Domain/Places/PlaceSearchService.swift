import Foundation

struct PlaceCandidate: Identifiable, Hashable {
    let id: UUID
    let name: String
    let address: String?
    let coordinate: GeographicCoordinate
    let category: PlaceCategory
    let providerPlaceID: String?
}

struct PlaceSearchQuery {
    var text: String = ""
    var categories: Set<PlaceCategory> = []
    var tags: Set<String> = []
    var center: GeographicCoordinate
    var radiusMeters: Double = 10_000
}

@MainActor
protocol PlaceSearchService {
    func search(
        _ query: PlaceSearchQuery
    ) async throws -> [PlaceCandidate]
}
