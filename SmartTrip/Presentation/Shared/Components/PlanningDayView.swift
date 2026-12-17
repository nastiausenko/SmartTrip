import SwiftUI

struct PlanningDayView: View {
    let date: String
    let weather: DailyWeather?

    var isCompact = false
    var isSelected = false
    var activityCount = 0
    var outsideStay = false

    private let cornerRadius: CGFloat = 14

    private var dateTitle: String {
        guard let value = try? Date.ISO8601FormatStyle()
            .year()
            .month()
            .day()
            .dateSeparator(.dash)
            .parse(date)
        else {
            return WeatherDisplay.date(date, weekday: false)
        }

        return value.formatted(
            .dateTime.weekday(.abbreviated).day().locale(L10n.locale),
        )
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(dateTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isSelected ? TripStyle.selectedDayText : TripStyle.ink)
                .lineLimit(1)

            weatherContent

            activityStatus
        }
        .frame(width: 94)
        .padding(.vertical, isCompact ? 6 : 8)
        .background {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(
                    isSelected
                        ? TripStyle.selectedDayBackground
                        : Color.white,
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(
                    isSelected
                        ? TripStyle.selectedDayAccent.opacity(0.4)
                        : TripStyle.secondary.opacity(0.12),
                    lineWidth: 1,
                )
        }
        .tripShadow(isSelected ? .selectedWeather : .weather)
        .overlay(alignment: .topTrailing) {
            if outsideStay {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(6)
            }
        }
        .contentShape(
            RoundedRectangle(cornerRadius: cornerRadius),
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(
            outsideStay ? L10n.text("Outside current stay dates") : "",
        )
    }

    // MARK: - Weather

    @ViewBuilder
    private var weatherContent: some View {
        if let weather {
            WeatherDayMetrics(
                day: weather,
                selected: false,
                showsSource: false,
            )
        } else {
            Image(systemName: "cloud")
                .font(.system(size: 26))
                .foregroundStyle(
                    TripStyle.secondary.opacity(0.6),
                )
                .frame(height: 30)

            Text("— / —")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(TripStyle.secondary)
        }
    }

    // MARK: - Activities

    private var activityStatus: some View {
        Group {
            if activityCount > 0 {
                Text(
                    L10n.count("%lld activities", activityCount),
                )
                .foregroundStyle(TripStyle.selectedDayText)
            } else {
                Text(L10n.count("%lld activities", 0))
                    .foregroundStyle(TripStyle.secondary.opacity(0.7))
                    .accessibilityLabel(L10n.text("No activities planned"))
            }
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .frame(minHeight: 16)
        .padding(.top, 2)
    }
}

// MARK: - Day strip

struct PlanningDayStrip: View {
    let model: ItineraryViewModel
    let weather: StayWeather?
    var isCompact = false
    let select: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.allDates, id: \.self) { date in
                        Button {
                            select(date)
                        } label: {
                            PlanningDayView(
                                date: date,
                                weather: weather?.days.first {
                                    $0.date == date
                                },
                                isCompact: isCompact,
                                isSelected: date == model.selectedDate,
                                activityCount: activityCount(for: date),
                                outsideStay: !model.dates.contains(date),
                            )
                        }
                        .buttonStyle(.plain)
                        .id(date)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 10)
            }
            .onAppear {
                if let selected = model.selectedDate {
                    proxy.scrollTo(selected, anchor: .center)
                }
            }
            .onChange(of: model.selectedDate) {
                if let selected = model.selectedDate {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(selected, anchor: .center)
                    }
                }
            }
        }
    }

    private func activityCount(for date: String) -> Int {
        model.savedDays.first {
            $0.date == date
        }?.items.count ?? 0
    }
}
