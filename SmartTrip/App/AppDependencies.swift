import Foundation
import SwiftData

@MainActor
struct AppDependencies {
    let backendHTTPClient: BackendHTTPClient
    #if DEBUG
    let backendHealthCheck = BackendDebugHealthCheck()
    #endif
    let packingListGenerationService: any PackingListGenerationService
    let weatherService: any WeatherService
    let tripRepository: any TripRepository
    let locationSearchService: any LocationSearchService

    static func live() throws -> AppDependencies {
        let container = try TripPersistence.makeContainer()
        let weatherService = OpenMeteoWeatherService()
        let backendClient = BackendHTTPClient(configuration: .live(), bearerToken: {
            #if DEBUG
            ProcessInfo.processInfo.environment["SMARTTRIP_BACKEND_BEARER_TOKEN"]
            #else
            nil
            #endif
        })
        return AppDependencies(
            backendHTTPClient: backendClient,
            packingListGenerationService: BackendPackingListGenerationService(client: backendClient, weatherService: weatherService),
            weatherService: weatherService,
            tripRepository: SwiftDataTripRepository(container: container),
            locationSearchService: MapKitLocationSearchService()
        )
    }
}
