import Foundation

enum WeatherPlanning {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    static func string(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func parse(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              string(date) == day
        else {
            return nil
        }
        return date
    }

    static func days(start: String, end: String) throws -> [String] {
        guard var date = parse(start), let last = parse(end), date <= last else {
            throw WeatherError.invalidPeriod
        }
        var days: [String] = []
        while date <= last {
            days.append(string(date))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else {
                throw WeatherError.invalidPeriod
            }
            date = next
        }
        return days
    }

    static func source(day: String, today: String, forecastEnd: String, archiveEnd: String? = nil) -> WeatherSource {
        if day < today {
            // Recent model data bridges the archive publication delay.
            return archiveEnd.map { day > $0 } == true ? .forecast : .historical
        }
        return day <= forecastEnd ? .forecast : .historicalEstimate
    }

    static func aggregate(day: String, observations: [DailyWeather], expected: Int) -> DailyWeather {
        var result = DailyWeather(date: day, source: .historicalEstimate, values: [:])
        for metric in WeatherMetric.allCases where metric != .precipitationProbability {
            let samples = observations.compactMap { row -> (String, Double)? in
                row.values[metric].map { (row.date, $0.value) }
            }
            guard !samples.isEmpty else {
                continue
            }
            let value: Double
            if metric == .condition {
                let counts = Dictionary(grouping: samples.map(\.1), by: { $0 }).mapValues(\.count)
                value = counts.keys
                    .sorted { counts[$0] == counts[$1] ? $0 < $1 : (counts[$0] ?? 0) > (counts[$1] ?? 0) }.first ?? 0
            } else {
                value = samples.map(\.1).reduce(0, +) / Double(samples.count)
            }
            result.values[metric] = WeatherValue(
                value: value,
                source: .historicalEstimate,
                observationDates: samples.map(\.0),
                sampleCount: samples.count,
                expectedSamples: expected,
            )
        }
        let rain = observations.compactMap { $0.values[.precipitation]?.value }
        if !rain
            .isEmpty
        {
            result.historicalRainFrequency = Double(rain.filter { $0 > 0.1 }.count) / Double(rain.count)
        }
        return result
    }
}
