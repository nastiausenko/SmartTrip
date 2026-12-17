import MapKit

@MainActor final class MapKitItineraryDirectionsService: ItineraryDirectionsService {
    private var cache: [[GeographicCoordinate]: (Date, ItineraryRoute)] = [:]
    func walkingRoute(points: [GeographicCoordinate]) async throws -> ItineraryRoute {
        guard points.count >= 2, points.allSatisfy(\.isValid) else {
            throw ItineraryError.invalid
        }
        if let cached = cache[points], Date().timeIntervalSince(cached.0) < 1800 {
            return cached.1
        }
        var paths: [[GeographicCoordinate]] = []
        var distance = 0.0, seconds = 0.0
        for index in 1 ..< points.count {
            try Task.checkCancellation()
            let request = MKDirections.Request()
            func item(_ coordinate: GeographicCoordinate) -> MKMapItem {
                MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                )))
            }
            request.source = item(points[index - 1]); request.destination = item(points[index]); request
                .transportType = .walking
            let directions = MKDirections(request: request)
            let response = try await withTaskCancellationHandler { try await directions.calculate() } onCancel: {
                Task { @MainActor in directions.cancel() }
            }
            guard let route = response.routes.first else {
                throw ItineraryError.invalid
            }
            var coordinates = [CLLocationCoordinate2D](
                repeating: CLLocationCoordinate2D(),
                count: route.polyline.pointCount,
            )
            route.polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: coordinates.count))
            paths.append(coordinates.map { GeographicCoordinate(latitude: $0.latitude, longitude: $0.longitude) })
            distance += route.distance; seconds += route.expectedTravelTime
        }
        try Task.checkCancellation()
        let result = ItineraryRoute(paths: paths, distanceMeters: distance, travelSeconds: seconds)
        if cache.count >= 128 {
            cache.removeAll()
        }
        cache[points] = (Date(), result)
        return result
    }
}
