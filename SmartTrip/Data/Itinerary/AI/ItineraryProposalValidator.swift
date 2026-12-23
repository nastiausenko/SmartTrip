import Foundation
import OSLog

struct ItineraryProposalValidator {
    func proposal(
        data: Data,
        context c: PreparedItineraryContext,
        newIDs: [String: UUID] = [:],
    ) throws -> ItineraryProposal {
        let response: ItineraryResponseDTO
        do {
            response = try .decode(data)
        } catch {
            Logger(subsystem: "SmartTrip", category: "ItineraryPlanning")
                .error("Proposal rejected: stage=decode, bytes=\(data.count)")
            throw ItineraryGenerationError.invalidResponse
        }
        func check(_ value: Bool, line: Int = #line) throws {
            if !value {
                Logger(subsystem: "SmartTrip", category: "ItineraryPlanning")
                    .error("Proposal rejected: validationLine=\(line), scope=\(c.settings.scope.rawValue, privacy: .public), targetDays=\(c.targetDates.count)")
                throw ItineraryGenerationError.invalidResponse
            }
        }
        try check(response.days.count == c.targetDates.count && Set(response.days.map(\.date)) == c.targetDates)
        let requestActivities = Dictionary(uniqueKeysWithValues: c.request.existingDays.flatMap(\.activities).map { (
            $0.ref,
            $0,
        ) })
        let active = Set(c.activityDates.filter { c.targetDates.contains($0.value) }.keys)
        let reservedPlaces = Set(c.request.existingDays.flatMap(\.activities).compactMap(\.placeRef))
        var seen = Set<String>(), addedPlaces = Set<String>(), result: [ItineraryDay] = []
        var count = 0
        for day in response.days.sorted(by: { $0.date < $1.date }) {
            var items: [ItineraryItem] = []
            var previousStart: Int?; var latestEnd = 0
            for (index, activity) in day.activities.enumerated() {
                count += 1; try check(count <= 250 && activity.order == index)
                var item: ItineraryItem
                if let ref = activity.activityRef {
                    try check(active.contains(ref) && seen.insert(ref).inserted)
                    guard let original = c.activities[ref],
                          let requestItem = requestActivities[ref]
                    else {
                        throw ItineraryGenerationError.invalidResponse
                    }
                    try check(requestItem.placeRef == activity.placeRef)
                    if c.settings.options.keepExistingActivities {
                        try check(
                            original.startMinute == nil || original.startMinute == activity
                                .recommendedStartMinute,
                        )
                        try check(
                            original.durationMinutes == nil || original.durationMinutes == activity
                                .recommendedDurationMinutes,
                        )
                    }
                    item = original
                } else {
                    guard let placeRef = activity.placeRef,
                          let place = c.places[placeRef]
                    else {
                        throw ItineraryGenerationError.invalidResponse
                    }
                    try check(!reservedPlaces.contains(placeRef) && addedPlaces.insert(placeRef).inserted)
                    item = place; item.id = newIDs["\(day.date):\(index)"] ?? UUID()
                }
                item.sortIndex = index; item.startMinute = activity.recommendedStartMinute; item
                    .durationMinutes = activity.recommendedDurationMinutes
                do { try item.validate() } catch { throw ItineraryGenerationError.invalidResponse }
                if let start = item.startMinute {
                    try check((previousStart == nil || start >= (previousStart ?? 0)) && start >= latestEnd)
                    previousStart = start
                    if let duration = item.durationMinutes {
                        latestEnd = start + duration
                    }
                    try validateLocalTime(date: day.date, minute: start, zone: c.input.timeZoneID)
                }
                items.append(item)
            }
            result.append(ItineraryDay(
                destinationID: c.input.destination.id,
                date: day.date,
                timeZoneID: c.input.timeZoneID,
                notes: c.input.days.first { $0.date == day.date }?.notes ?? "",
                items: items,
            ))
        }
        for day in result {
            func cost(_ items: [ItineraryItem]) -> Int { 120 + items
                .reduce(0) { $0 + ($1.durationMinutes ?? 90) } + max(
                    0,
                    items.count - 1,
                ) * 30
            }
            let old = c.input.days.first { $0.date == day.date }?.items ?? []
            try check(cost(day.items) <= max(600, c.settings.options.keepExistingActivities ? cost(old) : 0))
        }
        let omitted = Set(response.omittedActivityRefs)
        try check(
            omitted.count == response.omittedActivityRefs.count && omitted.isSubset(of: active) && omitted
                .isDisjoint(with: seen) && omitted.union(seen) == active,
        )
        try check(!c.settings.options.keepExistingActivities || omitted.isEmpty)
        let codes: Set = [
            "partialWeather",
            "unknownOpeningHours",
            "travelTimeUnverified",
            "outsideStayActivities",
            "limitedCapacity",
        ]
        try check(response.warnings.count <= 50)
        for warning in response.warnings {
            try check(
                codes
                    .contains(warning.code) && (warning.date == nil || c.targetDates.contains(warning.date ?? "")) &&
                    (warning.activityRef == nil || active.contains(warning.activityRef ?? "")),
            )
        }
        var changes: [ItineraryProposalChange] = []
        let before = c.input.days.filter { c.targetDates.contains($0.date) }
        let originalIDs = Set(before.flatMap(\.items).map(\.id))
        let resultingIDs = Set(result.flatMap(\.items).map(\.id))
        try check(resultingIDs.count == result.flatMap(\.items).count)
        for day in result {
            for item in day.items {
                if !originalIDs.contains(item.id) {
                    changes.append(.init(
                        activityID: item.id,
                        kind: .added,
                        fromDate: nil,
                        toDate: day.date,
                    )); continue
                }
                guard let oldDay = before.first(where: { $0.items.contains { $0.id == item.id } }),
                      let old = oldDay.items.first(where: { $0.id == item.id })
                else {
                    throw ItineraryGenerationError.invalidResponse
                }
                if oldDay.date != day.date {
                    changes.append(.init(
                        activityID: item.id,
                        kind: .moved,
                        fromDate: oldDay.date,
                        toDate: day.date,
                    ))
                }
                if old.startMinute != item.startMinute || old.durationMinutes != item
                    .durationMinutes
                {
                    changes.append(.init(
                        activityID: item.id,
                        kind: .timeChanged,
                        fromDate: oldDay.date,
                        toDate: day.date,
                    ))
                }
                if old.sortIndex != item.sortIndex {
                    changes.append(.init(
                        activityID: item.id,
                        kind: .reordered,
                        fromDate: oldDay.date,
                        toDate: day.date,
                    ))
                }
            }
        }
        for day in before {
            for item in day.items where !resultingIDs.contains(item.id) {
                changes.append(.init(
                    activityID: item.id,
                    kind: .removed,
                    fromDate: day.date,
                    toDate: nil,
                ))
            }
        }
        return ItineraryProposal(
            input: c.input,
            settings: c.settings,
            fingerprint: c.fingerprint,
            days: result,
            changes: changes,
            warningCodes: response.warnings.map(\.code),
            responseData: data,
            recommendedPlaces: c.recommendations,
        )
    }

    private func validateLocalTime(date: String, minute: Int, zone: String) throws {
        guard let timeZone = TimeZone(identifier: zone) else {
            throw ItineraryGenerationError.invalidResponse
        }
        let components = date.split(separator: "-").compactMap { Int($0) }
        guard components.count == 3 else {
            throw ItineraryGenerationError.invalidResponse
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let requested = DateComponents(
            year: components[0],
            month: components[1],
            day: components[2],
            hour: minute / 60,
            minute: minute % 60,
        )
        guard let value = calendar.date(from: requested) else {
            throw ItineraryGenerationError.invalidResponse
        }
        let actual = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: value)
        guard actual.year == requested.year, actual.month == requested.month, actual.day == requested.day,
              actual.hour == requested.hour,
              actual.minute == requested.minute
        else {
            throw ItineraryGenerationError.invalidResponse
        }
        let anchor = calendar.startOfDay(for: value).addingTimeInterval(-1)
        let time = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
        let first = calendar.nextDate(
            after: anchor,
            matching: time,
            matchingPolicy: .strict,
            repeatedTimePolicy: .first,
        )
        let last = calendar.nextDate(after: anchor, matching: time, matchingPolicy: .strict, repeatedTimePolicy: .last)
        guard first == last else {
            throw ItineraryGenerationError.invalidResponse
        }
    }
}
