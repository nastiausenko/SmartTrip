import Foundation
import MapKit

@MainActor
struct MapKitLocationSearchService: LocationSearchService {
    func search(query: String, addressesOnly: Bool) async throws -> [LocationCandidate] {
        try Task.checkCancellation()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if addressesOnly { request.resultTypes = .address }
        let response = try await MKLocalSearch(request: request).start()
        try Task.checkCancellation()
        return response.mapItems.map { item in
            LocationCandidate(
                id: UUID(),
                name: item.name ?? "Unknown",
                country: item.addressRepresentations?.regionName,
                address: item.address?.shortAddress,
                coordinate: GeographicCoordinate(
                    latitude: item.location.coordinate.latitude,
                    longitude: item.location.coordinate.longitude
                )
            )
        }
    }
}
