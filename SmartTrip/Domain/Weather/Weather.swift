import Foundation

@MainActor
protocol WeatherService {
    func weather(for destination: DestinationPlan, calendar: Calendar) async throws -> StayWeather
}

enum WeatherSource: String { case forecast, historical, historicalEstimate }
enum WeatherMetric: String, CaseIterable, Hashable {
    case minimumTemperature, maximumTemperature, precipitation, precipitationProbability, windSpeed, uvIndex, condition
}

struct WeatherValue {
    let value: Double
    let source: WeatherSource
    let observationDates: [String]
    let sampleCount: Int
    let expectedSamples: Int
}

struct DailyWeather {
    /// Destination-local calendar day, not an instant in the device time zone.
    let date: String
    let source: WeatherSource
    var values: [WeatherMetric: WeatherValue]
    var historicalRainFrequency: Double?
    var isComplete: Bool {
        let required: [WeatherMetric] = [
            .minimumTemperature,
            .maximumTemperature,
            .precipitation,
            .windSpeed,
            .condition,
        ]
        return required.allSatisfy { values[$0].map { $0.sampleCount == $0.expectedSamples } ?? false }
    }
}

struct StayWeather {
    let timezone: String
    let days: [DailyWeather]
    let issues: [String]
    let attribution = L10n.text("Weather data by Open-Meteo (CC BY 4.0)")
    /// Celsius, millimetres, km/h, probability in percent, UV dimensionless, WMO condition codes.
    var summary: [WeatherMetric: Double] {
        var result: [WeatherMetric: Double] = [:]
        for metric in WeatherMetric.allCases where metric != .condition {
            let values = days.compactMap { $0.values[metric]?.value }
            if !values.isEmpty {
                result[metric] = values.reduce(0, +) / Double(values.count)
            }
        }
        return result
    }

    var availableDays: Int { days.filter { !$0.values.isEmpty }.count }
}

enum WeatherError: LocalizedError {
    case missingLocationOrDates, invalidPeriod, invalidResponse, http(Int)
    var errorDescription: String? {
        switch self {
        case .missingLocationOrDates: L10n.text("Weather requires coordinates and both stay dates.")
        case .invalidPeriod: L10n.text("The weather period is invalid.")
        case .invalidResponse: L10n.text("The weather service returned an invalid response.")
        case let .http(code): L10n.format("Weather service returned HTTP %@.", String(describing: code))
        }
    }
}
