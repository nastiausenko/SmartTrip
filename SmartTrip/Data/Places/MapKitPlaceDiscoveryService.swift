import Foundation

@MainActor final class MapKitPlaceDiscoveryService: PlaceDiscoveryService {
    private let search: any PlaceSearchService
    private let cache: PlaceDiscoveryCache
    init(search: any PlaceSearchService, cache: PlaceDiscoveryCache? = nil) {
        self.search = search; self.cache = cache ?? PlaceDiscoveryCache()
    }

    func resolve(
        _ suggestions: [PlaceDiscoverySuggestion],
        center: GeographicCoordinate,
        radiusMeters: Double,
        limit: Int,
        excluding: [PlaceCandidate],
    ) async throws -> [PlaceCandidate] {
        guard center.isValid, radiusMeters.isFinite, radiusMeters > 0, (0 ... 48).contains(limit),
              suggestions.count <= 48
        else {
            throw LocationSearchError.locationUnavailable
        }
        var result: [PlaceCandidate] = []
        for suggestion in suggestions {
            if result.count >= limit {
                break
            }
            try Task.checkCancellation()
            guard suggestion.names
                .allSatisfy({
                    !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf16.count <= 100 && !$0
                        .unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }),
                (suggestion.aliases?.count ?? 0) <= 4
            else {
                continue
            }
            var candidates: [PlaceCandidate] = [], queried = Set<String>()
            for name in suggestion.names.prefix(7) {
                guard queried.insert(name.folding(
                    options: [.caseInsensitive, .widthInsensitive],
                    locale: Locale(identifier: "en_US_POSIX"),
                )).inserted else {
                    continue
                }
                let categories = PlaceDiscoveryResolver.compatible(suggestion.category)
                let key = "search:\(name)|\(categories.map(\.rawValue).sorted())|\(center.latitude)|\(center.longitude)|\(radiusMeters)"
                do {
                    if let cached = cache.candidates(for: key) {
                        candidates += cached
                    } else {
                        let found = try await search.search(PlaceSearchQuery(
                            text: name,
                            categories: categories,
                            center: center,
                            radiusMeters: radiusMeters,
                            usesAutocomplete: false,
                        ))
                        try Task.checkCancellation()
                        cache.store(found, for: key); candidates += found
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { continue }
                if let match = PlaceDiscoveryResolver.match(
                       suggestion,
                       candidates: candidates,
                       center: center,
                       radiusMeters: radiusMeters,
                       excluding: [],
                   ),
                   suggestion.providerPlaceID == match.providerPlaceID && suggestion
                       .providerPlaceID != nil || suggestion.names.map(PlaceDiscoveryResolver.normalized)
                       .contains(PlaceDiscoveryResolver.normalized(match.name))
                {
                    break
                }
            }
            if let match = PlaceDiscoveryResolver.match(
                suggestion,
                candidates: candidates,
                center: center,
                radiusMeters: radiusMeters,
                excluding: excluding + result,
            ) {
                result.append(match)
            }
        }
        try Task.checkCancellation()
        return result
    }
}
