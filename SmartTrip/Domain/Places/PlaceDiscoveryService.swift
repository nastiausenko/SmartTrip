import Foundation

struct PlaceDiscoverySuggestion: Decodable {
    let name: String
    let category: PlaceCategory
    var internationalName: String? = nil
    var localName: String? = nil
    var aliases: [String]? = nil
    // Only a caller's already verified provider ID may be used here, never an LLM-invented ID.
    var providerPlaceID: String? = nil
    var names: [String] { [name] + [internationalName, localName].compactMap(\.self) + (aliases ?? []) }
}

@MainActor protocol PlaceDiscoveryService {
    func resolve(
        _ suggestions: [PlaceDiscoverySuggestion],
        center: GeographicCoordinate,
        radiusMeters: Double,
        limit: Int,
        excluding: [PlaceCandidate],
    ) async throws -> [PlaceCandidate]
}
