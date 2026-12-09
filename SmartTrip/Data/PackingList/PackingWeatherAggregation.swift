import Foundation

enum PackingWeatherAggregation {
    static func summaries(_ weather: StayWeather, destinationRef: String) -> [PackingWeatherDTO] {
        [WeatherSource.forecast, .historical, .historicalEstimate].compactMap { source in
            let days = weather.days.filter { $0.source == source }
            guard !days.isEmpty, days.count <= 366 else {
                return nil
            }
            func value(_ day: DailyWeather, _ metric: WeatherMetric) -> Double? {
                guard let sample = day.values[metric], sample.source == source, sample.sampleCount > 0,
                      sample.value.isFinite
                else {
                    return nil
                }
                let range: ClosedRange<Double>
                switch metric {
                case .minimumTemperature, .maximumTemperature: range = -100 ... 70
                case .precipitation: range = 0 ... 10000
                case .precipitationProbability: range = 0 ... 100
                case .windSpeed: range = 0 ... 500
                case .uvIndex: range = 0 ... 30
                case .condition: return nil
                }
                return range.contains(sample.value) ? sample.value : nil
            }
            let usable = days.filter { day in
                WeatherMetric.allCases.contains { metric in
                    metric != .condition && (metric != .precipitationProbability || source == .forecast) && value(
                        day,
                        metric,
                    ) != nil
                }
            }
            guard !usable.isEmpty else {
                return nil
            }
            let low = usable.compactMap { value($0, .minimumTemperature) }.min()
            let high = usable.compactMap { value($0, .maximumTemperature) }.max()
            let maximumTemperature: Double? = if let low, let high, low > high {
                nil
            } else {
                high
            }
            let precipitation = usable.compactMap { value($0, .precipitation) }
            let sum = precipitation.reduce(0, +)
            // Do not imply complete rainfall coverage when some covered days lack precipitation.
            let precipitationSum = precipitation.count == usable.count && sum <= 10000 ? sum : nil
            var rainySamples = 0.0
            var samples = 0.0
            if source != .forecast {
                for day in usable {
                    guard let amount = value(day, .precipitation) else {
                        continue
                    }
                    if source == .historical {
                        samples += 1
                        if amount > 0.1 {
                            rainySamples += 1
                        }
                    } else if let frequency = day.historicalRainFrequency, frequency.isFinite,
                              (0 ... 1).contains(frequency),
                              let count = day.values[.precipitation]?.sampleCount, count > 0
                    {
                        samples += Double(count); rainySamples += frequency * Double(count)
                    }
                }
            }
            return PackingWeatherDTO(
                destinationRef: destinationRef, source: source.rawValue, coveredDays: usable.count,
                totalDays: days.count,
                minTemperatureCelsius: low,
                maxTemperatureCelsius: maximumTemperature,
                precipitationMillimeters: precipitationSum,
                precipitationProbabilityPercent: source == .forecast ? usable.compactMap { value(
                    $0,
                    .precipitationProbability,
                ) }.max() : nil,
                historicalRainFrequency: samples > 0 ? rainySamples / samples : nil,
                maxWindSpeedKmh: usable.compactMap { value($0, .windSpeed) }.max(),
                maxUvIndex: usable.compactMap { value($0, .uvIndex) }.max(),
            )
        }
    }
}
