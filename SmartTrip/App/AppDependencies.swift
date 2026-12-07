import SwiftData

@MainActor
struct AppDependencies {
    let weatherService: any WeatherService
    let tripRepository: any TripRepository
    let locationSearchService: any LocationSearchService

    static func live() throws -> AppDependencies {
        let container = try TripPersistence.makeContainer()
        return AppDependencies(
            weatherService: OpenMeteoWeatherService(),
            tripRepository: SwiftDataTripRepository(container: container),
            locationSearchService: MapKitLocationSearchService()
        )
    }
}
