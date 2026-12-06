import Foundation

struct LocationCandidate: Identifiable {
    let id: UUID
    let name: String
    let country: String?
    let address: String?
    let coordinate: GeographicCoordinate
}

@MainActor
protocol LocationSearchService {
    func search(query: String, addressesOnly: Bool) async throws -> [LocationCandidate]
}
