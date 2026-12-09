import CoreLocation
import Foundation

enum PlaceDiscoveryResolver {
    static func normalized(_ name: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        return latin.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX"),
        )
        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func distance(_ a: GeographicCoordinate, _ b: GeographicCoordinate) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(
            latitude: b.latitude,
            longitude: b.longitude,
        ))
    }

    static func samePlace(_ a: PlaceCandidate, _ b: PlaceCandidate) -> Bool {
        let left = a.alternateProviderIDs.union([a.providerPlaceID].compactMap(\.self))
        let right = b.alternateProviderIDs.union([b.providerPlaceID].compactMap(\.self))
        if !left.isEmpty, !right.isEmpty {
            return !left.isDisjoint(with: right)
        }
        return normalized(a.name) == normalized(b.name) && distance(a.coordinate, b.coordinate) <= 30
    }

    static func compatible(_ category: PlaceCategory) -> Set<PlaceCategory> {
        switch category {
        case .museum, .landmark: [.museum, .landmark]
        case .nature, .viewpoint: [.nature, .viewpoint, .landmark]
        case .food, .cafe: [.food, .cafe]
        default: [category]
        }
    }

    static func match(
        _ suggestion: PlaceDiscoverySuggestion,
        candidates: [PlaceCandidate],
        center: GeographicCoordinate,
        radiusMeters: Double,
        excluding: [PlaceCandidate],
    ) -> PlaceCandidate? {
        let names = Set(suggestion.names.map(normalized).filter { !$0.isEmpty })
        var matches: [(candidate: PlaceCandidate, score: Int)] = []
        for candidate in candidates {
            guard candidate.coordinate.isValid, compatible(suggestion.category).contains(candidate.category), distance(
                center,
                candidate.coordinate,
            ) <= min(radiusMeters, 30000) else {
                continue
            }
            if let knownID = suggestion.providerPlaceID,
               candidate.providerPlaceID != knownID && !candidate.alternateProviderIDs.contains(knownID)
            {
                continue
            }
            let canonical = normalized(candidate.name)
            let score: Int
            if let knownID = suggestion.providerPlaceID,
               knownID == candidate.providerPlaceID || candidate.alternateProviderIDs.contains(knownID)
            {
                score = 200
            } else if names.contains(canonical) {
                score = 100
            } else {
                // Only minor token variation is a fallback. Translation/aliases never prove identity alone.
                let tokens = Set(canonical.split(separator: " ").map(String.init))
                let similarity = names.map { name -> Double in
                    let other = Set(name.split(separator: " ").map(String.init))
                    guard min(tokens.count, other.count) >= 3 else {
                        return 0
                    }
                    return Double(tokens.intersection(other).count) / Double(max(1, tokens.union(other).count))
                }.max() ?? 0
                guard similarity >= 0.8 else {
                    continue
                }
                score = 70
            }
            if let index = matches.firstIndex(where: { samePlace($0.candidate, candidate) }) {
                if score > matches[index].score {
                    matches[index] = (candidate, score)
                }
            } else {
                matches.append((candidate, score))
            }
        }
        matches.sort { $0.score > $1.score }
        guard let best = matches.first, matches.count == 1 || best.score - matches[1].score >= 20,
              !excluding.contains(where: { samePlace(
                  $0,
                  best.candidate,
              ) || normalized($0.name) == normalized(best.candidate.name) && distance(
                  $0.coordinate,
                  best.candidate.coordinate,
              ) <= 30 })
        else {
            return nil
        }
        return best.candidate
    }
}
