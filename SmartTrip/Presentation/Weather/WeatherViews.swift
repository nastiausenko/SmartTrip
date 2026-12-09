import SwiftUI

extension EnvironmentValues {
    @Entry var weatherService: any WeatherService?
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
                    Text(L10n.text("Weather")).font(.system(size: 15, weight: .semibold))
                    Text(TripDateFormatting.range(start: destination.arrivalDate, end: destination.departureDate))
                        .font(.system(size: 12)).foregroundStyle(TripStyle.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if model
                    .weather !=
                    nil
                {
                    Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                }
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
                        Text(model.message ?? L10n.text("Weather unavailable")).font(.system(size: 12)).lineLimit(2)
                        if model.canRetry {
                            Button(L10n.text("Retry"), action: onRetry).font(.system(
                                size: 13,
                                weight: .semibold,
                            ))
                        }
                    }.foregroundStyle(TripStyle.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(height: 102)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
    }
}

private struct WeatherDayColumn: View {
    let day: DailyWeather
    var body: some View {
        VStack(spacing: 5) {
            Text(WeatherDisplay.date(day.date, weekday: true)).font(.system(size: 12, weight: .medium))
            Text(WeatherDisplay.date(day.date, weekday: false)).font(.system(size: 11))
                .foregroundStyle(TripStyle.secondary)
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
            size: showsSource ? 23 : 26,
        )
        .frame(height: showsSource ? 26 : 30)

        Text(
            "\(WeatherDisplay.temperature(day.values[.maximumTemperature]?.value)) / \(WeatherDisplay.temperature(day.values[.minimumTemperature]?.value))",
        )
        .font(.system(
            size: showsSource ? 12 : 14,
            weight: showsSource ? .regular : .medium,
        ))
        .foregroundStyle(selected ? .white : TripStyle.ink)
        .monospacedDigit()
        .lineLimit(1)

        if showsSource {
            Text(
                WeatherDisplay.source(day.source)
                    + (day.isComplete ? "" : L10n.text(" · Partial")),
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
                Section {
                    Text(L10n.text("Some weather data is unavailable.")).font(.subheadline)
                        .foregroundStyle(TripStyle.secondary)
                }
            }
            ForEach(weather.days, id: \.date) { day in
                Section {
                    HStack(spacing: 16) {
                        WeatherDayColumn(day: day)
                        VStack(alignment: .leading, spacing: 7) {
                            metric(
                                L10n.text("Precipitation"),
                                value: day.values[.precipitation]?.value,
                                unit: L10n.text("mm"),
                            )
                            metric(
                                L10n.text("Rain probability"),
                                value: day.values[.precipitationProbability]?.value,
                                unit: "%",
                            )
                            metric(L10n.text("Wind max"), value: day.values[.windSpeed]?.value, unit: L10n.text("km/h"))
                            metric(L10n.text("UV max"), value: day.values[.uvIndex]?.value, unit: "")
                            if let frequency = day.historicalRainFrequency {
                                Text(L10n.format(
                                    "Historical rain frequency: %@%",
                                    String(
                                        describing: (frequency * 100)
                                            .formatted(.number.precision(.fractionLength(0)).locale(L10n.locale)),
                                    ),
                                ))
                            }
                        }.font(.system(size: 12))
                    }
                    if day.source == .historicalEstimate {
                        let dates = Set(day.values.values.flatMap(\.observationDates)).sorted()
                        if let first = dates.first, let last = dates.last {
                            Text(L10n.format(
                                "Observations: %@ – %@",
                                String(describing: first),
                                String(describing: last),
                            )).font(.caption).foregroundStyle(TripStyle.secondary)
                        }
                    }
                    if !day
                        .isComplete
                    {
                        Text(L10n.text("Partial data")).font(.caption).foregroundStyle(TripStyle.secondary)
                    }
                } header: { Text(day.date) }
            }
            Section {
                Text(L10n.format("Time zone: %@", String(describing: weather.timezone)))
                if let url = URL(string: "https://open-meteo.com/") {
                    Link(weather.attribution, destination: url)
                }
            }.font(.caption)
        }
        .navigationTitle(L10n.format("Weather · %@", String(describing: destinationName)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .scrollContentBackground(.hidden)
        .background(TripStyle.background)
        .tint(TripStyle.blue)
        .preference(key: TripTabBarHiddenKey.self, value: true)
    }

    private func metric(_ title: String, value: Double?, unit: String) -> some View {
        Text(
            "\(title): \(value.map { $0.formatted(.number.precision(.fractionLength(0 ... 1)).locale(L10n.locale)) } ?? "—") \(unit)",
        )
    }
}

enum WeatherDisplay {
    static func date(_ day: String, weekday: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day) else {
            return day
        }
        formatter.locale = L10n.locale
        formatter.dateFormat = weekday ? "EEE" : "d MMM"
        return formatter.string(from: date)
    }

    static func temperature(_ value: Double?) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(0)).locale(L10n.locale)))°" } ?? "—"
    }

    static func source(_ source: WeatherSource) -> String {
        switch source {
        case .forecast: L10n.text("Forecast"); case .historical: L10n
            .text("Historical"); case .historicalEstimate: L10n.text("Typical weather")
        }
    }

    static func icon(_ code: Double?) -> String {
        guard let code else {
            return "questionmark.circle"
        }
        switch Int(code) {
        case 0: return "sun.max"
        case 1, 2: return "cloud.sun"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51 ... 67, 80 ... 82: return "cloud.rain"
        case 71 ... 77, 85, 86: return "cloud.snow"
        case 95 ... 99: return "cloud.bolt.rain"
        default: return "questionmark.circle"
        }
    }
}
