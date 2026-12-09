import Foundation
import MapKit

@MainActor
final class MapKitPlaceSearchService: PlaceSearchService {
    private let diagnostics: ((PlaceSearchDiagnostics) -> Void)?
    private let client: any MapKitPlaceSearchClient
    private struct Cached { let date: Date; let results: [PlaceCandidate]; let diagnostics: PlaceSearchDiagnostics }
    private var countries: [GeographicCoordinate: String] = [:]
    private var cache: [String: Cached] = [:]
    init(client: any MapKitPlaceSearchClient? = nil, diagnostics: ((PlaceSearchDiagnostics) -> Void)? = nil) {
        self.client = client ?? LiveMapKitPlaceSearchClient(); self.diagnostics = diagnostics
    }

    func search(_ query: PlaceSearchQuery) async throws -> [PlaceCandidate] {
        try Task.checkCancellation()
        guard query.center.isValid, query.radiusMeters.isFinite,
              query.radiusMeters > 0
        else {
            throw LocationSearchError.locationUnavailable
        }
        let radius = min(query.radiusMeters, 30000)
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let categories = Self.mapKitCategories(for: query.categories)
        if !query.categories.isEmpty && categories.isEmpty {
            return []
        }
        let key = "\(text)|\(query.categories.map(\.rawValue).sorted())|\(query.tags.sorted())|\(query.center)|\(radius)|\(query.usesAutocomplete)"
        if let cached = cache[key], Date().timeIntervalSince(cached.date) < 60 {
            var trace = cached.diagnostics; trace.cacheHit = true; trace.networkRequests = 0
            diagnostics?(trace); return cached.results
        }
        let country: String?
        if let cached = countries[query.center] {
            country = cached
        } else {
            country = try await client.countryCode(at: query.center)
            if let country {
                countries[query.center] = country
            }
        }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: query.center.latitude, longitude: query.center.longitude),
            latitudinalMeters: radius * 2,
            longitudinalMeters: radius * 2,
        )
        let filter = categories.isEmpty ? nil : MKPointOfInterestFilter(including: categories)
        var batches: [(String, MapKitPlaceSearchBatch)] = []
        var networkRequests = 0
        var lastError: Error?
        func append(_ label: String, _ operation: () async throws -> MapKitPlaceSearchBatch) async throws {
            networkRequests += 1
            do { let batch = try await operation(); try Task.checkCancellation(); networkRequests += max(
                0,
                batch.requestCount - 1,
            ); batches.append((label, batch)) } catch is CancellationError { throw CancellationError() }
            catch { lastError = error }
        }
        if text.isEmpty {
            if let request = try Self
                .pointRequest(for: query)
            {
                try await append("poi") { try await client.points(request) }
            }
            let initial = Self.process(batches.flatMap(\.1.items), query: query)
            // POI fetch is capped at 2 km on current MapKit. Broader user regions need bounded full searches.
            if initial.results.count < 12 || radius > MKLocalPointsOfInterestRequest.maxRadius {
                for term in Self.supplementTerms(for: query).prefix(4) {
                    let request = Self.textRequest(term, region: region, filter: filter)
                    try await append("supplement:\(term)") { try await client.search(request) }
                }
            }
        } else {
            let request = Self.textRequest(text, region: region, filter: filter)
            try await append("text") { try await client.search(request) }
            if query.usesAutocomplete {
                try await append("autocomplete") { try await client.autocomplete(
                    text: text,
                    region: region,
                    filter: filter,
                    limit: 3,
                ) }
            }
        }
        try Task.checkCancellation()
        guard !batches.isEmpty else {
            throw lastError ?? LocationSearchError.locationUnavailable
        }
        let orderedBatches = text.isEmpty ? batches.filter { $0.0 != "poi" } + batches
            .filter { $0.0 == "poi" } : batches
        let raw = orderedBatches.flatMap(\.1.items)
        let domestic = raw.filter { Self.matchesCountry($0.placemark.isoCountryCode, expected: country) }
        var support: [String: Int] = [:]
        for (source, batch) in batches {
            for key in Set(batch.items.compactMap(Self.makeCandidate).map(Self.identityKey)) {
                support[key, default: 0] += source == "supplement:tourist attractions" ? 3 : 1
            }
        }
        let processed = Self.process(domestic, query: query, support: support)
        var trace = PlaceSearchDiagnostics(
            requestedRadiusMeters: radius,
            poiRadiusMeters: text.isEmpty ? min(radius, MKLocalPointsOfInterestRequest.maxRadius) : nil,
            rankingRadiusMeters: radius,
            mapKitCount: raw.count,
            mappedCount: processed.mapped.count,
            geographicCount: processed.geographic.count,
            categoryCount: processed.filtered.count,
            deduplicatedCount: processed.results.count,
            rankedCount: processed.results.count,
            categories: Dictionary(grouping: processed.mapped, by: { $0.category.rawValue }).mapValues(\.count),
        )
        trace.sources = Dictionary(uniqueKeysWithValues: batches.map { ($0.0, $0.1.items.count) }); trace
            .networkRequests = networkRequests
        diagnostics?(trace)
        if !processed.results.isEmpty {
            if cache.count >= 64 {
                cache.removeAll()
            }
            cache[key] = Cached(date: Date(), results: processed.results, diagnostics: trace)
        }
        return processed.results
    }

    static func matchesCountry(_ code: String?, expected: String?) -> Bool {
        guard let expected else {
            return true
        }
        return code?.uppercased() == expected.uppercased()
    }

    static func textRequest(
        _ text: String,
        region: MKCoordinateRegion,
        filter: MKPointOfInterestFilter?,
    ) -> MKLocalSearch.Request {
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = text; request
            .resultTypes = .pointOfInterest
        request.region = region; request.regionPriority = .required; request.pointOfInterestFilter = filter
        return request
    }

    static func supplementTerms(for query: PlaceSearchQuery) -> [String] {
        let terms: [PlaceCategory: String] = [
            .museum: "museums",
            .landmark: "historic landmarks",
            .nature: "parks",
            .viewpoint: "scenic viewpoints",
            .food: "restaurants",
            .cafe: "cafes",
            .shopping: "shopping",
            .entertainment: "cultural attractions",
            .nightlife: "nightlife",
        ]
        if !query.categories
            .isEmpty
        {
            return query.categories.sorted { $0.rawValue < $1.rawValue }.compactMap { terms[$0] }
        }
        var result = ["tourist attractions", "museums", "historic landmarks", "parks"]
        if !query.tags.isEmpty, interestCategories(query.tags).contains(.food) {
            result[3] = "restaurants"
        }
        return result
    }

    private static func identityKey(_ place: PlaceCandidate) -> String { place
        .providerPlaceID ?? "\(PlaceDiscoveryResolver.normalized(place.name))|\(place.coordinate)"
    }

    static func process(
        _ items: [MKMapItem],
        query: PlaceSearchQuery,
        support: [String: Int] = [:],
    )
        -> (
            mapped: [PlaceCandidate],
            geographic: [PlaceCandidate],
            filtered: [PlaceCandidate],
            results: [PlaceCandidate],
        )
    {
        let mapped = items.compactMap(makeCandidate)
        let geographic = mapped.filter { PlaceDiscoveryResolver.distance(query.center, $0.coordinate) <= min(
            query.radiusMeters,
            30000,
        ) }
        let filtered = geographic.filter { candidate in
            if !query.categories.isEmpty {
                return query.categories.contains(candidate.category)
            }
            return !query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || candidate.category != .other
        }
        return (mapped, geographic, filtered, rankedUnique(filtered, query: query, support: support))
    }

    static func interestCategories(_ tags: Set<String>) -> Set<PlaceCategory> {
        var categories: Set<PlaceCategory> = []
        for tag in tags {
            switch tag.lowercased() {
            case "architecture", "history": categories.formUnion([.landmark, .museum])
            case "art", "culture": categories.formUnion([.museum, .landmark, .entertainment])
            case "nature": categories.insert(.nature)
            case "local food": categories.formUnion([.food, .cafe])
            case "photography": categories.formUnion([.landmark, .nature, .viewpoint])
            case "family friendly": categories.formUnion([.museum, .nature, .entertainment])
            default: break
            }
        }
        return categories.isEmpty ? [.landmark, .museum, .viewpoint] : categories
    }

    static func pointRequest(for query: PlaceSearchQuery) throws -> MKLocalPointsOfInterestRequest? {
        guard query.center.isValid, query.radiusMeters.isFinite,
              query.radiusMeters > 0
        else {
            throw LocationSearchError.locationUnavailable
        }
        var categories = mapKitCategories(for: query.categories.isEmpty ? Set<PlaceCategory>([
            .landmark,
            .museum,
            .nature,
            .viewpoint,
        ]).union(query.tags.isEmpty ? [] : interestCategories(query.tags)) : query.categories)
        // Broad categories are useful when explicitly selected, but not all subtypes are tourist recommendations.
        if query.categories.isEmpty {
            categories.removeAll { [.movieTheater, .campground].contains($0) }
        }
        guard !categories.isEmpty else {
            return nil
        }
        let request = MKLocalPointsOfInterestRequest(
            center: CLLocationCoordinate2D(latitude: query.center.latitude, longitude: query.center.longitude),
            radius: min(query.radiusMeters, 30000, MKLocalPointsOfInterestRequest.maxRadius),
        )
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: categories)
        return request
    }

    static func rankedUnique(
        _ candidates: [PlaceCandidate],
        query: PlaceSearchQuery,
        support: [String: Int] = [:],
    ) -> [PlaceCandidate] {
        let origin = CLLocation(latitude: query.center.latitude, longitude: query.center.longitude)
        let radius = max(1, min(query.radiusMeters, 30000))
        var unique: [(place: PlaceCandidate, distance: Double, index: Int)] = []
        for (index, candidate) in candidates.enumerated() {
            guard candidate.coordinate.isValid, !candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  query.categories.isEmpty || query.categories.contains(candidate.category)
            else {
                continue
            }
            let distance = origin.distance(from: CLLocation(
                latitude: candidate.coordinate.latitude,
                longitude: candidate.coordinate.longitude,
            ))
            guard distance <= radius,
                  !unique.contains(where: { PlaceDiscoveryResolver.samePlace($0.place, candidate) })
            else {
                continue
            }
            unique.append((candidate, distance, index))
        }
        let interests = query.tags.isEmpty ? Set<PlaceCategory>() : interestCategories(query.tags)
        let text = PlaceDiscoveryResolver.normalized(query.text)
        func baseScore(_ value: (place: PlaceCandidate, distance: Double, index: Int)) -> Double {
            let category: Double = switch value.place.category {
            case .landmark, .museum, .viewpoint: 70
            case .nature: 45
            case .entertainment: 30
            case .food, .cafe: 20
            default: 5
            }
            let match = !text.isEmpty && PlaceDiscoveryResolver.normalized(value.place.name).contains(text) ? 100.0 : 0
            return (text.isEmpty ? category : 0) + (interests.contains(value.place.category) ? 100 : 0) + match
                + Double(min(30, max(0, support[identityKey(value.place), default: 1] - 1) * 10))
                + 15 * (1 - value.distance / radius) + (text.isEmpty ? 10 : 50) / Double(value.index + 1)
        }
        var result: [PlaceCandidate] = [], counts: [PlaceCategory: Int] = [:]
        while !unique.isEmpty {
            let best = unique.indices.max { left, right in
                let l = baseScore(unique[left]) - (text.isEmpty ? Double(counts[
                    unique[left].place.category,
                    default: 0,
                ] * 20) : 0)
                let r = baseScore(unique[right]) - (text.isEmpty ? Double(counts[
                    unique[right].place.category,
                    default: 0,
                ] * 20) : 0)
                return l == r ? unique[left].index > unique[right].index : l < r
            } ?? 0
            let place = unique.remove(at: best).place
            result.append(place); counts[place.category, default: 0] += 1
        }
        return result
    }

    private static func makeCandidate(from item: MKMapItem) -> PlaceCandidate? {
        guard let name = item.name,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }

        if item.pointOfInterestCategory == nil, let city = item.addressRepresentations?.cityName,
           PlaceDiscoveryResolver.normalized(name) == PlaceDiscoveryResolver.normalized(city)
        {
            return nil
        }
        let coordinate = GeographicCoordinate(
            latitude: item.location.coordinate.latitude,
            longitude: item.location.coordinate.longitude,
        )

        guard coordinate.isValid else {
            return nil
        }

        return PlaceCandidate(
            id: UUID(),
            name: name,
            address: item.address?.fullAddress,
            coordinate: coordinate,
            category: placeCategory(from: item.pointOfInterestCategory),
            providerPlaceID: item.identifier?.rawValue,
            alternateProviderIDs: Set(item.alternateIdentifiers.map(\.rawValue)),
        )
    }

    private static func mapKitCategories(
        for categories: Set<PlaceCategory>,
    ) -> [MKPointOfInterestCategory] {
        categories.flatMap { category -> [MKPointOfInterestCategory] in
            switch category {
            case .landmark:
                [.landmark, .castle, .fortress, .nationalMonument]

            case .museum:
                [.museum]

            case .nature:
                [.park, .nationalPark, .beach, .campground, .hiking]

            case .food:
                [.restaurant, .foodMarket]

            case .cafe:
                [.cafe, .bakery]

            case .shopping:
                [.store]

            case .entertainment:
                [.amusementPark, .aquarium, .movieTheater, .theater, .zoo]

            case .nightlife:
                [.nightlife]

            case .viewpoint:
                if #available(iOS 27.0, *) {
                    [.scenicView]
                } else {
                    []
                }

            case .other:
                []
            }
        }
    }

    private static func placeCategory(
        from category: MKPointOfInterestCategory?,
    ) -> PlaceCategory {
        guard let category else {
            return .other
        }

        if #available(iOS 27.0, *), category == .scenicView {
            return .viewpoint
        }

        switch category {
        case .landmark, .castle, .fortress, .nationalMonument:
            return .landmark

        case .museum:
            return .museum

        case .park, .nationalPark, .beach, .campground, .hiking:
            return .nature

        case .restaurant, .foodMarket:
            return .food

        case .cafe, .bakery:
            return .cafe

        case .store:
            return .shopping

        case .amusementPark, .aquarium, .movieTheater, .theater, .zoo:
            return .entertainment

        case .nightlife:
            return .nightlife

        default:
            return .other
        }
    }
}
