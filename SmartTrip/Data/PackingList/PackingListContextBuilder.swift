import Foundation

struct PackingListContextBuilder {
    let calendar: Calendar

    init(calendar: Calendar) {
        var transportCalendar = Calendar(identifier: .gregorian)
        transportCalendar.timeZone = calendar.timeZone
        self.calendar = transportCalendar
    }

    func makeRequest(trip: TripPlan, language: String, activities: [PackingActivity],
                     scope: PackingListScope = .trip, plannedActivities: [UUID: [String]] = [:]) throws -> PackingListRequestDTO {
        let existingItems = scope.existingItems(in: trip)
        let trip = try scope.context(for: trip)
        let language = language.replacingOccurrences(of: "_", with: "-")
        guard language.utf16.count <= 35,
              language.range(of: "\\A[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})*\\z", options: .regularExpression) != nil,
              trip.destinations.count <= 20,
              Set(trip.destinations.map(\.id)).count == trip.destinations.count
        else {
            throw PackingListGenerationError.invalidContext
        }
        let schedule = TripSchedule(calendar: calendar)
        try schedule.validate(trip)
        let duration = schedule.days(for: trip)
        if let duration, !(1 ... 366).contains(duration) {
            throw PackingListGenerationError.invalidContext
        }
        guard !trip.destinations.isEmpty || duration != nil else {
            throw PackingListGenerationError.invalidContext
        }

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
            return PackingDestinationDTO(
                ref: "d\(index + 1)",
                city: city,
                country: countryValue,
                arrivalDate: arrival,
                departureDate: departure,
                plannedActivities: plannedActivities[destination.id].flatMap { $0.isEmpty ? nil : $0 },
            )
        }
        guard existingItems.count <= 300 else { throw PackingListGenerationError.invalidContext }
        let refs = Dictionary(uniqueKeysWithValues: trip.destinations.enumerated().map { ($0.element.id, "d\($0.offset + 1)") })
        let existing = try existingItems.map { item in
            guard validPackingText(item.name, limit: 100), validPackingText(item.category, limit: 100),
                  item.quantity.map({ (1 ... Int(Int32.max)).contains($0) }) ?? true else {
                throw PackingListGenerationError.invalidContext
            }
            return PackingExistingItemDTO(name: item.name, category: item.category, quantity: item.quantity,
                                          isCompleted: item.isCompleted,
                                          destinationRefs: item.isGeneral ? [] : item.destinationIDs.compactMap { refs[$0] })
        }
        for destination in trip.destinations {
            let names = plannedActivities[destination.id] ?? []
            guard names.count <= 60, names.allSatisfy({ validPackingText($0, limit: 100) }) else {
                throw PackingListGenerationError.invalidContext
            }
        }
        let selected = Set(activities)
        return PackingListRequestDTO(
            language: language, durationDays: duration, destinations: destinations, weather: nil,
            activities: selected.isEmpty ? nil : PackingActivity.allCases.filter(selected.contains).map(\.rawValue),
            scope: scope.requestValue, existingItems: existing,
        )
    }

    private func day(_ date: Date) throws -> String {
        let components = calendar.dateComponents([.era, .year, .month, .day], from: date)
        guard components.era == 1, let year = components.year, (1 ... 9999).contains(year),
              let month = components.month,
              let day = components.day
        else {
            throw PackingListGenerationError.invalidContext
        }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}

func validPackingText(_ value: String, limit: Int) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf16.count <= limit &&
        value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } &&
        value.unicodeScalars.contains { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
}
