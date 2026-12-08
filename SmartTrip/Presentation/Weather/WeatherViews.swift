import SwiftUI

private struct WeatherServiceKey: EnvironmentKey {
    static let defaultValue: (any WeatherService)? = nil
}

extension EnvironmentValues {
    var weatherService: (any WeatherService)? {
        get { self[WeatherServiceKey.self] }
        set { self[WeatherServiceKey.self] = newValue }
    }
}

struct DestinationWeatherCard: View {
    let destination: DestinationPlan
    let model: DestinationWeatherModel
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "cloud.sun").font(.system(size: 23)).foregroundStyle(TripStyle.blue).frame(width: 26)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Weather").font(.system(size: 15, weight: .semibold))
                    Text(TripDateFormatting.range(start: destination.arrivalDate, end: destination.departureDate))
                        .font(.system(size: 12)).foregroundStyle(TripStyle.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if model.weather != nil { Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(TripStyle.secondary) }
            }.frame(height: 42, alignment: .leading)
            Group {
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let weather = model.weather {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(weather.days, id: \.date) { day in WeatherDayColumn(day: day) }
                        }
                    }
                } else {
                    VStack(spacing: 6) {
                        Text(model.message ?? "Weather unavailable").font(.system(size: 12)).lineLimit(2)
                        if model.canRetry { Button("Retry", action: onRetry).font(.system(size: 13, weight: .semibold)) }
                    }.foregroundStyle(TripStyle.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(height: 102)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct WeatherDayColumn: View {
    let day: DailyWeather
    var body: some View {
        VStack(spacing: 5) {
            Text(WeatherDisplay.date(day.date, weekday: true)).font(.system(size: 12, weight: .medium))
            Text(WeatherDisplay.date(day.date, weekday: false)).font(.system(size: 11)).foregroundStyle(TripStyle.secondary)
            WeatherDayMetrics(day: day)
        }.frame(width: 90, height: 102)
    }
}

struct WeatherDayMetrics: View {
    let day: DailyWeather

    var selected = false
    var showsSource = true

    var body: some View {
        WeatherIcon(
            condition: day.values[.condition]?.value,
            size: showsSource ? 23 : 26
        )
        .frame(height: showsSource ? 26 : 30)

        Text(
            "\(WeatherDisplay.temperature(day.values[.maximumTemperature]?.value)) / \(WeatherDisplay.temperature(day.values[.minimumTemperature]?.value))"
        )
        .font(.system(
            size: showsSource ? 12 : 14,
            weight: showsSource ? .regular : .medium
        ))
        .foregroundStyle(selected ? .white : TripStyle.ink)
        .monospacedDigit()
        .lineLimit(1)

        if showsSource {
            Text(
                WeatherDisplay.source(day.source)
                    + (day.isComplete ? "" : " · Partial")
            )
            .font(.system(size: 9))
            .foregroundStyle(selected ? .white : TripStyle.secondary)
            .multilineTextAlignment(.center)
        }
    }
}

struct WeatherDetailsView: View {
    let weather: StayWeather
    let destinationName: String
    var body: some View {
        List {
            if !weather.issues.isEmpty {
                Section { Text("Some weather data is unavailable.").font(.subheadline).foregroundStyle(TripStyle.secondary) }
            }
            ForEach(weather.days, id: \.date) { day in
                Section {
                    HStack(spacing: 16) {
                        WeatherDayColumn(day: day)
                        VStack(alignment: .leading, spacing: 7) {
                            metric("Precipitation", value: day.values[.precipitation]?.value, unit: "mm")
                            metric("Rain probability", value: day.values[.precipitationProbability]?.value, unit: "%")
                            metric("Wind max", value: day.values[.windSpeed]?.value, unit: "km/h")
                            metric("UV max", value: day.values[.uvIndex]?.value, unit: "")
                            if let frequency = day.historicalRainFrequency {
                                Text("Historical rain frequency: \((frequency * 100).formatted(.number.precision(.fractionLength(0))))%")
                            }
                        }.font(.system(size: 12))
                    }
                    if day.source == .historicalEstimate {
                        let dates = Set(day.values.values.flatMap(\.observationDates)).sorted()
                        if let first = dates.first, let last = dates.last {
                            Text("Observations: \(first) – \(last)").font(.caption).foregroundStyle(TripStyle.secondary)
                        }
                    }
                    if !day.isComplete { Text("Partial data").font(.caption).foregroundStyle(TripStyle.secondary) }
                } header: { Text(day.date) }
            }
            Section {
                Text("Time zone: \(weather.timezone)")
                if let url = URL(string: "https://open-meteo.com/") { Link(weather.attribution, destination: url) }
            }.font(.caption)
        }
        .navigationTitle("Weather · \(destinationName)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .scrollContentBackground(.hidden)
        .background(TripStyle.background)
        .tint(TripStyle.blue)
        .preference(key: TripTabBarHiddenKey.self, value: true)
    }
    private func metric(_ title: String, value: Double?, unit: String) -> some View {
        Text("\(title): \(value.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—") \(unit)")
    }
}

enum WeatherDisplay {
    static func date(_ day: String, weekday: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day) else { return day }
        formatter.locale = .current
        formatter.dateFormat = weekday ? "EEE" : "d MMM"
        return formatter.string(from: date)
    }
    static func temperature(_ value: Double?) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(0))))°" } ?? "—"
    }
    static func source(_ source: WeatherSource) -> String {
        switch source { case .forecast: "Forecast"; case .historical: "Historical"; case .historicalEstimate: "Typical weather" }
    }
    static func icon(_ code: Double?) -> String {
        guard let code else { return "questionmark.circle" }
        switch Int(code) {
        case 0: return "sun.max"
        case 1, 2: return "cloud.sun"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51...67, 80...82: return "cloud.rain"
        case 71...77, 85, 86: return "cloud.snow"
        case 95...99: return "cloud.bolt.rain"
        default: return "questionmark.circle"
        }
    }
}
