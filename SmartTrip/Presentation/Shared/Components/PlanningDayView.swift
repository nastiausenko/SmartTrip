import SwiftUI

struct PlanningDayView: View {
    let date: String
    let weather: DailyWeather?
    var isSelected = false
    var hasActivities = false
    var outsideStay = false
    var body: some View {
        VStack(spacing: 6) {
            Text(WeatherDisplay.date(date, weekday: true)).font(.system(size: 13, weight: .semibold))
            Text(WeatherDisplay.date(date, weekday: false)).font(.system(size: 13))
            if let weather { WeatherDayMetrics(day: weather, selected: isSelected) }
            else {
                Image(systemName: "cloud.slash").font(.system(size: 23))
                Text("— / —").font(.system(size: 12))
                Text("No weather").font(.system(size: 9))
            }
            Image(systemName: hasActivities ? "circle.fill" : "circle").font(.system(size: 8))
            if outsideStay { Text("Outside stay").font(.system(size: 9)) }
        }
        .foregroundStyle(isSelected ? .white : TripStyle.secondary)
        .frame(width: 92).padding(.vertical, 12)
        .background(isSelected ? TripStyle.blue : .clear, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(date), \(hasActivities ? "Activities planned" : "No activities"), \(outsideStay ? "Outside stay" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PlanningDayStrip: View {
    let model: ItineraryViewModel
    let weather: StayWeather?
    let select: (String) -> Void
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.allDates, id: \.self) { date in
                        Button { select(date) } label: {
                            PlanningDayView(date: date, weather: weather?.days.first { $0.date == date }, isSelected: date == model.selectedDate, hasActivities: model.hasActivities(date), outsideStay: !model.dates.contains(date))
                        }.buttonStyle(.plain).id(date)
                    }
                }
            }
            .onAppear { if let selected = model.selectedDate { proxy.scrollTo(selected, anchor: .center) } }
            .onChange(of: model.selectedDate) { if let selected = model.selectedDate { withAnimation { proxy.scrollTo(selected, anchor: .center) } } }
        }
    }
}
