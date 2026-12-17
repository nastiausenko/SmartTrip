import Foundation
import Observation

@MainActor
@Observable
final class DestinationWeatherModel {
    private(set) var weather: StayWeather?
    private(set) var isLoading = false
    private(set) var message: String?
    private(set) var canRetry = false
    private var requestID = UUID()

    func load(destination: DestinationPlan, service: any WeatherService?) async {
        let id = UUID()
        requestID = id
        weather = nil; message = nil; canRetry = false; isLoading = false
        guard let coordinate = destination.coordinate, coordinate.isValid else {
            message = L10n.text("Location not set"); return
        }
        guard destination.arrivalDate != nil, destination.departureDate != nil else {
            message = L10n.text("Stay dates not set"); return
        }
        guard let service else {
            message = L10n.text("Weather unavailable"); return
        }
        isLoading = true
        defer {
            if requestID == id {
                isLoading = false
            }
        }
        do {
            let result = try await service.weather(for: destination, calendar: .current)
            guard requestID == id, !Task.isCancelled else {
                return
            }
            weather = result
        } catch {
            guard requestID == id, !Task.isCancelled else {
                return
            }
            message = L10n.error(error); canRetry = true
        }
    }
}

struct DestinationWeatherRequest: Hashable {
    let coordinate: GeographicCoordinate?
    let arrival: Date?
    let departure: Date?
    let retry: UUID
}
