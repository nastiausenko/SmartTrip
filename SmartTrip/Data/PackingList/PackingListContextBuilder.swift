import Foundation

struct PackingListContextBuilder {
    let calendar: Calendar

    init(calendar: Calendar) {
        var transportCalendar = Calendar(identifier: .gregorian)
        transportCalendar.timeZone = calendar.timeZone
        self.calendar = transportCalendar
    }

    func makeRequest(trip: TripPlan, language: String, activities: [PackingActivity]) throws -> PackingListRequestDTO {
        let language = language.replacingOccurrences(of: "_", with: "-")
        guard language.utf16.count <= 35,
              language.range(of: "\\A[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})*\\z", options: .regularExpression) != nil,
              trip.destinations.count <= 20,
              Set(trip.destinations.map(\.id)).count == trip.destinations.count,
              TripSchedule(calendar: calendar).isValid(startDate: trip.startDate, endDate: trip.endDate) else {
            throw PackingListGenerationError.invalidContext
        }
        let start = trip.startDate ?? trip.destinations.first?.arrivalDate
        let end = trip.endDate ?? trip.destinations.last?.departureDate
        let duration = TripSchedule(calendar: calendar).days(startDate: start, endDate: end)
        if !TripSchedule(calendar: calendar).isValid(startDate: start, endDate: end) { throw PackingListGenerationError.invalidContext }
        if let duration, !(1...366).contains(duration) { throw PackingListGenerationError.invalidContext }
        guard !trip.destinations.isEmpty || duration != nil else { throw PackingListGenerationError.invalidContext }

        var knownDates: [String] = []
        let destinations = try trip.destinations.enumerated().map { index, destination in
            let city = destination.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let country = destination.country?.trimmingCharacters(in: .whitespacesAndNewlines)
            // The API requires a country string; do not infer a missing country from a city name.
            let countryValue = country.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown"
            guard validPackingText(city, limit: 100), validPackingText(countryValue, limit: 100) else {
                throw PackingListGenerationError.invalidContext
            }
            let arrival = try destination.arrivalDate.map(day)
            let departure = try destination.departureDate.map(day)
            for date in [arrival, departure].compactMap({ $0 }) {
                if let previous = knownDates.last, date < previous { throw PackingListGenerationError.invalidContext }
                knownDates.append(date)
            }
            return PackingDestinationDTO(ref: "d\(index + 1)", city: city, country: countryValue, arrivalDate: arrival, departureDate: departure)
        }
        if let first = knownDates.first, let last = knownDates.last,
           let firstDate = WeatherPlanning.parse(first), let lastDate = WeatherPlanning.parse(last),
           let span = TripSchedule(calendar: WeatherPlanning.calendar).days(startDate: firstDate, endDate: lastDate) {
            guard span <= 366, duration.map({ span <= $0 }) ?? true else { throw PackingListGenerationError.invalidContext }
        }
        let selected = Set(activities)
        return PackingListRequestDTO(
            language: language, durationDays: duration, destinations: destinations, weather: nil,
            activities: selected.isEmpty ? nil : PackingActivity.allCases.filter(selected.contains).map(\.rawValue)
        )
    }

    private func day(_ date: Date) throws -> String {
        let components = calendar.dateComponents([.era, .year, .month, .day], from: date)
        guard components.era == 1, let year = components.year, (1...9999).contains(year),
              let month = components.month, let day = components.day else { throw PackingListGenerationError.invalidContext }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}

func validPackingText(_ value: String, limit: Int) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf16.count <= limit &&
        value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } &&
        value.unicodeScalars.contains { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
}

