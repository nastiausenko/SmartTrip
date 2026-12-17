import Foundation

struct ItineraryRoute {
    let paths: [[GeographicCoordinate]]
    let distanceMeters: Double
    let travelSeconds: Double
}

@MainActor protocol ItineraryDirectionsService {
    func walkingRoute(points: [GeographicCoordinate]) async throws -> ItineraryRoute
}
