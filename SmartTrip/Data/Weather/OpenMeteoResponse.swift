import Foundation

struct OpenMeteoResponse: Decodable {
    let timezone: String
    let daily: [String: [Double?]]
    let times: [String]
    enum CodingKeys: String, CodingKey { case timezone, daily }
    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        timezone = try root.decode(String.self, forKey: .timezone)
        let dailyDecoder = try root.superDecoder(forKey: .daily)
        let container = try dailyDecoder.container(keyedBy: Key.self)
        times = try container.decode([String].self, forKey: Key(stringValue: "time"))
        var values: [String: [Double?]] = [:]
        for key in container.allKeys where key.stringValue != "time" {
            values[key.stringValue] = try container.decodeIfPresent([Double?].self, forKey: key)
        }
        daily = values
        guard TimeZone(identifier: timezone) != nil, Set(times).count == times.count,
              times.allSatisfy({ WeatherPlanning.parse($0) != nil }),
              values.values.allSatisfy({ $0.count == times.count })
        else {
            throw WeatherError.invalidResponse
        }
    }

    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue _: Int) { nil }
    }

    func rows(source: WeatherSource) -> [DailyWeather] {
        let fields: [(WeatherMetric, String)] = [
            (.minimumTemperature, "temperature_2m_min"),
            (.maximumTemperature, "temperature_2m_max"),
            (.precipitation, "precipitation_sum"),
            (.precipitationProbability, "precipitation_probability_max"),
            (.windSpeed, "wind_speed_10m_max"),
            (.uvIndex, "uv_index_max"),
            (.condition, "weather_code"),
        ]
        return times.enumerated().map { index, day in
            var row = DailyWeather(date: day, source: source, values: [:])
            for (metric, key) in fields {
                guard let values = daily[key], let value = values[index], value.isFinite,
                      metric == .minimumTemperature || metric == .maximumTemperature || value >= 0
                else {
                    continue
                }
                if metric == .precipitationProbability, source != .forecast || value > 100 {
                    continue
                }
                row.values[metric] = WeatherValue(
                    value: value,
                    source: source,
                    observationDates: source == .forecast ? [] : [day],
                    sampleCount: 1,
                    expectedSamples: 1,
                )
            }
            return row
        }
    }
}
