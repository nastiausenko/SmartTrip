import CryptoKit
import Foundation
import OSLog

struct PreparedItineraryContext {
    let input: ItineraryGenerationInput
    let settings: ItineraryGenerationSettings
    var request: ItineraryRequestDTO
    let places: [String: ItineraryItem]
    let activities: [String: ItineraryItem]
    let activityDates: [String: String]
    let targetDates: Set<String>
    let fingerprint: String
    let recommendations: [ItineraryItem]
}

struct ItineraryContextBuilder {
    private func invalidContext(line: Int = #line) -> ItineraryGenerationError {
        Logger(subsystem: "SmartTrip", category: "ItineraryPlanning")
            .error("Context rejected: validationLine=\(line)")
        return .invalidContext
    }

    func prepare(
        _ input: ItineraryGenerationInput,
        settings: ItineraryGenerationSettings,
        recommendations: [ItineraryItem] = [],
    ) throws -> PreparedItineraryContext {
        let calendar = ItineraryCalendar(timeZoneID: input.timeZoneID)
        guard let zone = TimeZone(identifier: input.timeZoneID), let start = input.destination.arrivalDate,
              let end = input.destination.departureDate,
              settings.language
                  .range(of: "\\A[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})*\\z", options: .regularExpression) != nil,
              settings.language.count <= 35
        else {
            throw invalidContext()
        }
        var scheduleCalendar = Calendar(identifier: .gregorian); scheduleCalendar.timeZone = zone
        try TripSchedule(calendar: scheduleCalendar).validate(TripPlan(
            name: "Context",
            destinations: [input.destination],
            startDate: input.tripStartDate,
            endDate: input.tripEndDate,
        ))
        guard let span = scheduleCalendar.dateComponents([.day], from: start, to: end).day,
              (0 ... 30).contains(span)
        else {
            throw invalidContext()
        }
        let dates = try calendar.dates(for: input.destination)
        guard (1 ... 31).contains(dates.count), input.days.count <= 181, input.places.count <= 100,
              Set(input.days.map(\.date)).count == input.days.count,
              Set(input.places.map(\.id)).count == input.places.count
        else {
            throw invalidContext()
        }
        let targets: Set<String>
        if settings.scope == .selectedDay {
            guard let date = settings.selectedDate,
                  dates.contains(date)
            else {
                throw invalidContext()
            }
            targets = [date]
        } else {
            guard settings.selectedDate == nil
            else {
                throw invalidContext()
            }; targets = Set(dates)
        }
        func validText(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text
            .utf16.count <= 100 && !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
        guard validText(input.destination.name), input.destination.country.map(validText) ?? true,
              input.days.allSatisfy({ $0.destinationID == input.destination.id && $0.timeZoneID == input.timeZoneID })
        else {
            throw invalidContext()
        }
        var placeMap: [String: ItineraryItem] = [:]
        var priorities: [String: String] = [:]
        func placeRef(_ item: ItineraryItem, priority: String? = nil) -> String {
            if let existing = placeMap.keys.sorted()
                .first(where: { placeMap[$0]?.referencesSamePlace(as: item) == true })
            {
                return existing
            }
            let ref = "p\(placeMap.count + 1)"; placeMap[ref] = item; priorities[ref] = priority; return ref
        }
        for place in input.places.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            try place.validate()
            guard place.destinationID == input.destination.id,
                  validText(place.name)
            else {
                throw invalidContext()
            }
            if settings.placeSelection == .recommendedPlaces {
                continue
            }
            _ = placeRef(
                ItineraryItem(
                    savedPlaceID: place.id,
                    title: place.name,
                    placeCoordinate: place.coordinate,
                    placeCategory: place.category,
                    providerPlaceID: place.providerPlaceID,
                ),
                priority: place.priority.rawValue,
            )
        }
        var activityMap: [String: ItineraryItem] = [:], activityDates: [String: String] = [:]
        var ids = Set<UUID>()
        var existingDays: [ItineraryRequestDTO.Day] = []
        for day in input.days.sorted(by: { $0.date < $1.date }) {
            try calendar.validate(day.date)
            var activities: [ItineraryRequestDTO.Activity] = []
            for (index, item) in day.items.sorted(by: { $0.sortIndex < $1.sortIndex }).enumerated() {
                try item.validate()
                guard ids.insert(item.id).inserted,
                      validText(item.title)
                else {
                    throw invalidContext()
                }
                let ref = "a\(activityMap.count + 1)"
                activityMap[ref] = item; activityDates[ref] = day.date
                let saved = item.savedPlaceID.flatMap { id in input.places.first { $0.id == id } }
                if item.savedPlaceID != nil, saved == nil {
                    throw invalidContext()
                }
                let point = saved?.coordinate ?? item.placeCoordinate
                let place = point != nil ? placeRef(saved.map { ItineraryItem(
                    savedPlaceID: $0.id,
                    title: $0.name,
                    placeCoordinate: $0.coordinate,
                    placeCategory: $0.category,
                    providerPlaceID: $0.providerPlaceID,
                ) } ?? item) : nil
                activities.append(.init(
                    ref: ref,
                    placeRef: place,
                    title: item.title,
                    order: index,
                    startMinute: item.startMinute,
                    durationMinutes: item.durationMinutes,
                ))
            }
            existingDays.append(.init(date: day.date, activities: activities))
        }
        var recommendedRefs = Set<String>()
        var uniqueRecommendations: [ItineraryItem] = []
        guard settings.placeSelection != .myPlaces || recommendations.isEmpty,
              recommendations.count <= 48
        else {
            throw invalidContext()
        }
        for item in recommendations {
            try item.validate()
            guard item.savedPlaceID == nil, item.placeCoordinate?.isValid == true, item.isAISuggested == true,
                  item.placeCategory != nil,
                  validText(item.title)
            else {
                throw invalidContext()
            }
            let own = input.places.map { ItineraryItem(
                savedPlaceID: $0.id,
                title: $0.name,
                placeCoordinate: $0.coordinate,
                placeCategory: $0.category,
                providerPlaceID: $0.providerPlaceID,
            ) } + input.days.flatMap(\.items)
            guard !own.contains(where: { $0.referencesSamePlace(as: item) })
            else {
                throw invalidContext()
            }
            let ref = placeRef(item)
            if recommendedRefs.insert(ref).inserted {
                uniqueRecommendations.append(item)
            }
        }
        if uniqueRecommendations.count != recommendations.count {
            Logger(subsystem: "SmartTrip", category: "ItineraryPlanning")
                .info("Recommendations deduplicated: input=\(recommendations.count), unique=\(uniqueRecommendations.count)")
        }
        guard activityMap.count <= 150, placeMap.count <= 100 else {
            throw invalidContext()
        }
        if let accommodation = input
            .accommodation
        {
            try accommodation.validate(); guard accommodation.destinationID == input.destination.id
            else {
                throw invalidContext()
            }
        }
        let request = ItineraryRequestDTO(
            language: settings.language,
            scope: settings.scope.rawValue,
            selectedDate: settings.selectedDate,
            destination: .init(
                ref: "d1",
                name: input.destination.name,
                country: input.destination.country,
                arrivalDate: calendar.day(start),
                departureDate: calendar.day(end),
                timeZoneID: input.timeZoneID,
            ),
            options: settings.options,
            placeSelection: settings.placeSelection.rawValue,
            places: placeMap.keys.sorted().compactMap { ref -> ItineraryRequestDTO.Place? in
                guard let item = placeMap[ref] else {
                    return nil
                }
                return .init(
                    ref: ref,
                    name: item.title,
                    coordinate: item.placeCoordinate,
                    category: item.placeCategory?.rawValue,
                    priority: settings.options.placePriorities ? priorities[ref] : nil,
                    isRecommendation: recommendedRefs.contains(ref),
                )
            },
            existingDays: existingDays,
            accommodation: settings.options.accommodationLocation ? input.accommodation
                .map { .init(coordinate: $0.coordinate) } : nil,
            weather: nil,
        )
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        struct Fingerprint: Encodable {
            let input: ItineraryGenerationInput; let settings: ItineraryGenerationSettings; let recommendations: [
                ItineraryItem
            ]
        }
        let normalized = ItineraryGenerationInput(
            repositoryScopeID: input.repositoryScopeID,
            tripID: input.tripID,
            destination: input.destination,
            tripStartDate: input.tripStartDate,
            tripEndDate: input.tripEndDate,
            places: input.places.sorted { $0.id.uuidString < $1.id.uuidString },
            days: input.days.sorted { $0.date < $1.date },
            accommodation: input.accommodation,
            timeZoneID: input.timeZoneID,
        )
        let fingerprint = try SHA256.hash(data: encoder.encode(Fingerprint(
            input: normalized,
            settings: settings,
            recommendations: uniqueRecommendations,
        ))).map { String(format: "%02x", $0) }.joined()
        return PreparedItineraryContext(
            input: input,
            settings: settings,
            request: request,
            places: placeMap,
            activities: activityMap,
            activityDates: activityDates,
            targetDates: targets,
            fingerprint: fingerprint,
            recommendations: uniqueRecommendations,
        )
    }
}
