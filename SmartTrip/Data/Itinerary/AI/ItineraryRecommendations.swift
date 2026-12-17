import CoreLocation
import Foundation

typealias ItineraryRecommendationName = PlaceDiscoverySuggestion
struct ItineraryRecommendationNames: Decodable {
    let places: [ItineraryRecommendationName]
    static func decode(_ data: Data) throws -> Self {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], Set(root.keys) == ["places"],
              let entries = root["places"] as? [[String: Any]], entries.count <= 48,
              entries.allSatisfy({ Set($0.keys).isSubset(of: [
                  "name",
                  "category",
                  "internationalName",
                  "localName",
                  "aliases",
              ]) && $0["name"] != nil && $0["category"] != nil })
        else {
            throw ItineraryGenerationError.invalidResponse
        }
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.places
            .allSatisfy({
                ($0.aliases?.count ?? 0) <= 4 && $0.names
                    .allSatisfy {
                        !$0.isEmpty && $0.utf16.count <= 100 && !$0.unicodeScalars
                            .contains(where: CharacterSet.controlCharacters.contains)
                    } && !$0.name
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.utf16.count <= 100 && !$0.name
                    .unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) && $0.category != .other })
        else {
            throw ItineraryGenerationError.invalidResponse
        }
        return result
    }
}

enum ItineraryRecommendationVerification {
    static func budget(context: PreparedItineraryContext) -> Int {
        guard context.settings.placeSelection != .myPlaces else {
            return 0
        }
        let slots = context.targetDates.reduce(0) { total, date in
            let items = context.settings.options.keepExistingActivities ? context.input.days.first { $0.date == date }?
                .items ?? [] : []
            let occupied = items.reduce(0) { $0 + ($1.durationMinutes ?? 90) } + max(0, items.count - 1) * 30
            return total + max(0, (600 - 120 - occupied) / 80)
        }
        let unplannedOwnCount = context.settings.placeSelection == .combined ? context.input.places.filter { place in
            !context.input.days.flatMap(\.items).contains { item in
                item.savedPlaceID == place.id || item.referencesSamePlace(as: ItineraryItem(
                    title: place.name,
                    placeCoordinate: place.coordinate,
                    providerPlaceID: place.providerPlaceID,
                ))
            }
        }.count : 0
        return min(48, max(0, slots - unplannedOwnCount), max(0, 100 - context.request.places.count))
    }

    static func match(
        _ suggestion: ItineraryRecommendationName,
        candidates: [PlaceCandidate],
        center: GeographicCoordinate,
        excluded: [ItineraryItem],
    ) -> ItineraryItem? {
        let excludedCandidates = excluded.compactMap { item -> PlaceCandidate? in
            guard let coordinate = item.placeCoordinate else {
                return nil
            }
            return PlaceCandidate(
                id: item.id,
                name: item.title,
                address: nil,
                coordinate: coordinate,
                category: item.placeCategory ?? .other,
                providerPlaceID: item.providerPlaceID,
            )
        }
        guard let candidate = PlaceDiscoveryResolver.match(
                  suggestion,
                  candidates: candidates,
                  center: center,
                  radiusMeters: 30000,
                  excluding: excludedCandidates,
              ),
              !excluded
                  .contains(where: {
                      $0.placeCoordinate == nil && PlaceDiscoveryResolver.normalized($0.title) == PlaceDiscoveryResolver
                          .normalized(candidate.name)
                  })
        else {
            return nil
        }
        return ItineraryItem(
            title: candidate.name,
            placeCoordinate: candidate.coordinate,
            placeCategory: candidate.category,
            providerPlaceID: candidate.providerPlaceID,
            isAISuggested: true,
        )
    }
}
