import Foundation
import OSLog

@MainActor struct ItineraryPlanQuality {
    static let log = Logger(subsystem: "SmartTrip", category: "ItineraryPlanning")
    static func weatherComplete(_ day: DailyWeather) -> Bool {
        day.values[.minimumTemperature] != nil && day.values[.maximumTemperature] != nil && day
            .values[.condition] != nil
    }

    static func candidateTarget(days: Int) -> Int { min(48, max(0, days) * 6) }
    func evaluate(
        data: Data,
        context: PreparedItineraryContext,
        directions: any ItineraryDirectionsService,
    ) async throws -> Data {
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var days = root["days"] as? [[String: Any]]
        else {
            throw ItineraryGenerationError.invalidResponse
        }
        let used = Set(
            (context.request.existingDays.flatMap(\.activities).compactMap(\.placeRef)) + days
                .flatMap { ($0["activities"] as? [[String: Any]] ?? []).compactMap { $0["placeRef"] as? String } },
        )
        var available = context.request.places.filter { !used.contains($0.ref) }.sorted {
            func score(_ priority: String?) -> Int { priority == "mustVisit" ? 2 : priority == "wantToVisit" ? 1 : 0 }
            return context.settings.options.placePriorities && score($0.priority) > score($1.priority)
        }
        var unverified = false, limited = false, requests = 0
        for i in days.indices {
            guard var activities = days[i]["activities"] as? [[String: Any]]
            else {
                throw ItineraryGenerationError.invalidResponse
            }

            if context.settings.placeSelection != .myPlaces {
                let target = min(4, activities.count + Int(ceil(Double(available.count) / Double(days.count - i))))
                func cost(_ values: [[String: Any]]) -> Int {
                    120 + values.reduce(0) { $0 + ($1["recommendedDurationMinutes"] as? Int ?? 90) }
                        + max(0, values.count - 1) * 30
                }
                let original = context.request.existingDays.first { $0.date == days[i]["date"] as? String }?.activities ?? []
                let baseline = 120 + original.reduce(0) { $0 + ($1.durationMinutes ?? 90) }
                    + max(0, original.count - 1) * 30
                let capacity = max(600, context.settings.options.keepExistingActivities ? baseline : 0)
                while activities.count < target, !available.isEmpty {
                    guard cost(activities) + 90 + (activities.isEmpty ? 0 : 30) <= capacity else {
                        limited = true
                        break
                    }
                    let place = available.removeFirst()
                    let end = activities
                        .map {
                            ($0["recommendedStartMinute"] as? Int ?? 540) +
                                ($0["recommendedDurationMinutes"] as? Int ?? 90)
                        }.max() ?? 480
                    guard end + 120 <= 1080 else {
                        break
                    }
                    activities.append([
                        "activityRef": NSNull(),
                        "placeRef": place.ref,
                        "order": activities.count,
                        "recommendedStartMinute": end + 30,
                        "recommendedDurationMinutes": 90,
                    ])
                }
            }
            if activities.count < 2 {
                limited = true
            }
            for j in activities.indices where j > 0 {
                func point(_ a: [String: Any]) -> GeographicCoordinate? {
                    if let ref = a["placeRef"] as? String {
                        return context.places[ref]?.placeCoordinate
                    }
                    if let ref = a["activityRef"] as? String {
                        return context.activities[ref]?.placeCoordinate
                    }
                    return nil
                }
                guard let a = point(activities[j - 1]), let b = point(activities[j]),
                      requests < 48
                else {
                    unverified = true; continue
                }
                requests += 1
                do {
                    let route = try await directions.walkingRoute(points: [a, b])
                    guard route.travelSeconds.isFinite, route.travelSeconds >= 0 else {
                        unverified = true; continue
                    }
                    if let start = activities[j - 1]["recommendedStartMinute"] as? Int,
                       let duration = activities[j - 1]["recommendedDurationMinutes"] as? Int,
                       let next = activities[j]["recommendedStartMinute"] as? Int
                    {
                        let earliest = start + duration + Int(ceil(route.travelSeconds / 60))
                        if next < earliest {
                            if context.settings.options.keepExistingActivities,
                               let ref = activities[j]["activityRef"] as? String,
                               context.activities[ref]?
                                   .startMinute != nil
                            {
                                throw ItineraryGenerationError.invalidResponse
                            }
                            guard earliest + (activities[j]["recommendedDurationMinutes"] as? Int ?? 90) <= 1440
                            else {
                                throw ItineraryGenerationError.invalidResponse
                            }
                            activities[j]["recommendedStartMinute"] = earliest
                        }
                    } else {
                        unverified = true
                    }
                } catch is CancellationError { throw CancellationError() }
                catch let error as ItineraryGenerationError { throw error }
                catch { unverified = true }
            }
            days[i]["activities"] = activities
        }
        var codes = Set((root["warnings"] as? [[String: Any]] ?? []).compactMap { $0["code"] as? String })
        codes.subtract(["partialWeather", "travelTimeUnverified", "limitedCapacity"])
        if context.settings.options.weatherConditions,
           context.targetDates
               .contains(where: { date in
                   !(context.request.weather?.contains { $0.date == date && $0.isComplete } ?? false)
               })
        {
            codes.insert("partialWeather")
        }
        if unverified {
            codes.insert("travelTimeUnverified")
        }
        if limited {
            codes.insert("limitedCapacity")
        }
        codes.insert("unknownOpeningHours")
        root["days"] = days
        root["warnings"] = codes.sorted()
            .map { ["code": $0, "date": NSNull(), "activityRef": NSNull()] as [String: Any] }
        Self.log
            .info(
                "Quality: days=\(days.count), spareCandidates=\(available.count), directions=\(requests), incomplete=\(limited), unverifiedTravel=\(unverified)",
            )
        return try JSONSerialization.data(withJSONObject: root)
    }
}
