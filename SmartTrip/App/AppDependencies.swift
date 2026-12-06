import SwiftData

@MainActor
struct AppDependencies {
    let tripRepository: any TripRepository
    let locationSearchService: any LocationSearchService

    static func live() throws -> AppDependencies {
        let container = try TripPersistence.makeContainer()
        return AppDependencies(
            tripRepository: SwiftDataTripRepository(container: container),
            locationSearchService: MapKitLocationSearchService()
        )
    }
}
