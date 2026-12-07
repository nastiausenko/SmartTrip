import Foundation
import SwiftData

@MainActor
struct AppDependencies {
    let backendHTTPClient: BackendHTTPClient
    #if DEBUG
    let backendHealthCheck = BackendDebugHealthCheck()
    #endif
    let weatherService: any WeatherService
    let tripRepository: any TripRepository
    let locationSearchService: any LocationSearchService

    static func live() throws -> AppDependencies {
        let container = try TripPersistence.makeContainer()
        return AppDependencies(
            backendHTTPClient: BackendHTTPClient(configuration: .live(), bearerToken: {
                #if DEBUG
                ProcessInfo.processInfo.environment["SMARTTRIP_BACKEND_BEARER_TOKEN"]
                #else
                nil
                #endif
            }),
            weatherService: OpenMeteoWeatherService(),
            tripRepository: SwiftDataTripRepository(container: container),
            locationSearchService: MapKitLocationSearchService()
        )
    }
}
