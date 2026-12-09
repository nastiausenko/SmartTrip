import Foundation
import MapKit

@MainActor
final class MapKitAccommodationSearchService: AccommodationSearchService {
    private let searchRadiusMeters: CLLocationDistance = 30000

    func search(query: String, near coordinate: GeographicCoordinate) async throws -> [LocationCandidate] {
        try Task.checkCancellation()
        guard coordinate.isValid else {
            throw LocationSearchError.locationUnavailable
        }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return []
        }
        let center = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.hotel])
        request.region = MKCoordinateRegion(
            center: center,
            latitudinalMeters: searchRadiusMeters * 2,
            longitudinalMeters: searchRadiusMeters * 2,
        )
        let search = MKLocalSearch(request: request)
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
        try Task.checkCancellation()
        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return response.mapItems.compactMap { item in
            guard let name = item.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  origin.distance(from: item.location) <= searchRadiusMeters
            else {
                return nil
            }
            let point = GeographicCoordinate(
                latitude: item.location.coordinate.latitude,
                longitude: item.location.coordinate.longitude,
            )
            guard point.isValid else {
                return nil
            }
            return LocationCandidate(
                id: UUID(),
                name: name,
                country: item.addressRepresentations?.regionName,
                address: item.address?.fullAddress,
                coordinate: point,
            )
        }
    }
}
