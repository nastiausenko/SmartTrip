import Foundation

@MainActor
final class OpenMeteoWeatherService: WeatherService {
    private let session: URLSession
    private let historicalYears: Int
    private let now: () -> Date
    private var cache: [URL: (Date, OpenMeteoResponse)] = [:]
    private var pending: [URL: Task<OpenMeteoResponse, Error>] = [:]
    private var tail: Task<OpenMeteoResponse, Error>?

    init(session: URLSession = .shared, historicalYears: Int = 5, now: @escaping () -> Date = Date.init) {
        self.session = session
        self.historicalYears = max(1, min(historicalYears, 80))
        self.now = now
    }

    func weather(for destination: DestinationPlan, calendar: Calendar = .current) async throws -> StayWeather {
        guard let coordinate = destination.coordinate, coordinate.isValid,
              let arrival = destination.arrivalDate, let departure = destination.departureDate
        else {
            throw WeatherError.missingLocationOrDates
        }
        // Stored stay dates represent calendar selections in the caller's calendar.
        func day(_ date: Date) -> String {
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        let requested = try WeatherPlanning.days(start: day(arrival), end: day(departure))
        let forecast = try await fetch(coordinate: coordinate, start: nil, end: nil)
        guard let zone = TimeZone(identifier: forecast.timezone) else {
            throw WeatherError.invalidResponse
        }
        var local = Calendar(identifier: .gregorian); local.timeZone = zone
        let today = dayInCalendar(now(), calendar: local)
        guard let todayDate = WeatherPlanning.parse(today),
              let endDate = WeatherPlanning.calendar.date(byAdding: .day, value: 15, to: todayDate),
              let archiveDate = WeatherPlanning.calendar.date(byAdding: .day, value: -5, to: todayDate)
        else {
            throw WeatherError.invalidPeriod
        }
        let forecastEnd = WeatherPlanning.string(endDate)
        let archiveEnd = WeatherPlanning.string(archiveDate)
        var issues: [String] = []
        var historical: [String: DailyWeather] = [:]
        let past = requested.filter { $0 < today && $0 <= archiveEnd && $0 >= "1940-01-01" }
        if let first = past.first, let last = past.last {
            do {
                let response = try await fetch(coordinate: coordinate, start: first, end: last)
                for row in response.rows(source: .historical) {
                    historical[row.date] = row
                }
            } catch is CancellationError { throw CancellationError() }
            catch { issues.append(error.localizedDescription) }
        }
        var samples: [String: DailyWeather] = [:]
        var years: [Int] = []
        if requested.contains(where: { $0 > forecastEnd }) {
            let latestYear = WeatherPlanning.calendar.component(.year, from: archiveDate) - 1
            years = (0 ..< historicalYears).map { latestYear - $0 }.filter { $0 >= 1940 }
            // Fetch only the calendar envelope needed in each completed reference year.
            let months = requested.filter { $0 > forecastEnd }.map { String($0.suffix(5)) }.sorted()
            for year in years {
                guard let first = months.first, let last = months.last else {
                    continue
                }
                let start = "\(year)-\(first == "02-29" && WeatherPlanning.parse("\(year)-02-29") == nil ? "02-28" : first)"
                let end = "\(year)-\(last == "02-29" && WeatherPlanning.parse("\(year)-02-29") == nil ? "02-28" : last)"
                do {
                    let response = try await fetch(coordinate: coordinate, start: start, end: end)
                    for row in response.rows(source: .historical) {
                        samples[row.date] = row
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { issues.append("\(year): \(error.localizedDescription)") }
            }
        }
        let predictions = Dictionary(uniqueKeysWithValues: forecast.rows(source: .forecast).map { ($0.date, $0) })
        let days = requested.map { date -> DailyWeather in
            let source = WeatherPlanning.source(day: date, today: today, forecastEnd: forecastEnd, archiveEnd: archiveEnd)
            switch source {
            case .forecast: return predictions[date] ?? DailyWeather(date: date, source: source, values: [:])
            case .historical: return historical[date] ?? DailyWeather(date: date, source: source, values: [:])
            case .historicalEstimate:
                // Missing Feb 29 samples stay missing; never substitute another calendar day.
                let observations = years.compactMap { samples["\($0)-\(date.suffix(5))"] }
                return WeatherPlanning.aggregate(day: date, observations: observations, expected: historicalYears)
            }
        }
        if days
            .contains(where: { !$0.isComplete })
        {
            issues.append(L10n.text("Some daily weather observations or metrics are unavailable."))
        }
        return StayWeather(timezone: forecast.timezone, days: days, issues: issues)
    }

    private func dayInCalendar(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func fetch(
        coordinate: GeographicCoordinate,
        start: String?,
        end: String?,
    ) async throws -> OpenMeteoResponse {
        let archive = start != nil
        var components =
            URLComponents(
                string: archive ? "https://archive-api.open-meteo.com/v1/archive" :
                    "https://api.open-meteo.com/v1/forecast",
            )
        var fields = "temperature_2m_min,temperature_2m_max,precipitation_sum,weather_code,wind_speed_10m_max"
        if !archive {
            fields += ",precipitation_probability_max,uv_index_max"
        }
        var parameters = [
            "latitude": String(coordinate.latitude),
            "longitude": String(coordinate.longitude),
            "timezone": "auto",
            "daily": fields,
            "temperature_unit": "celsius",
            "wind_speed_unit": "kmh",
            "precipitation_unit": "mm",
        ]
        if let start,
           let end
        {
            parameters["start_date"] = start; parameters["end_date"] = end; parameters["models"] = "era5"
        } else {
            parameters["forecast_days"] = "16"
            parameters["past_days"] = "5"
        }
        components?.queryItems = parameters.sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else {
            throw WeatherError.invalidPeriod
        }
        try Task.checkCancellation()
        if let (expires, response) = cache[url], expires > now() {
            return response
        }
        if let task = pending[url] {
            return try await task.value
        }
        let previous = tail
        let task = Task { [session] in
            _ = await previous?.result
            try Task.checkCancellation()
            var request = URLRequest(url: url); request.timeoutInterval = 30
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw WeatherError.invalidResponse
            }
            guard http.statusCode == 200 else {
                throw WeatherError.http(http.statusCode)
            }
            return try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
        }
        pending[url] = task; tail = task
        defer {
            pending[url] = nil; if pending.isEmpty {
                tail = nil
            }
        }
        let response = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        // Bounded memory-only cache: one hour for forecasts, one day for archive data.
        cache = cache.filter { $0.value.0 > now() }
        if cache.count >= 100, let key = cache.keys.first {
            cache[key] = nil
        }
        cache[url] = (now().addingTimeInterval(archive ? 86400 : 3600), response)
        try Task.checkCancellation()
        return response
    }
}
