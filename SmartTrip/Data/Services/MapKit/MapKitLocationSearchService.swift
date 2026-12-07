import Foundation
import MapKit

@MainActor
final class MapKitLocationSearchService: LocationSearchService {
    private var completions: [UUID: MKLocalSearchCompletion] = [:]
    private var completionOrder: [UUID] = []
    private let maximumCachedCompletions = 200

    func search(query: String) async throws -> [LocationCandidate] {
        try Task.checkCancellation()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let request = MapKitCompletionRequest()
        async let cityMatches = try? searchCities(query: query)
        let suggestions: [MKLocalSearchCompletion]
        do {
            suggestions = try await request.search(query: query)
        } catch {
            let cities = await cityMatches ?? []
            try Task.checkCancellation()
            if !cities.isEmpty { return cities }
            throw error
        }
        let cities = await cityMatches ?? []
        try Task.checkCancellation()

        var seen: Set<String> = []
        let candidates = suggestions.compactMap { completion -> LocationCandidate? in
            let name = completion.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let context = completion.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  seen.insert(name.lowercased() + "\n" + context.lowercased()).inserted else { return nil }
            let id = UUID()
            completions[id] = completion
            completionOrder.append(id)
            return LocationCandidate(id: id, name: name, country: nil, address: context.isEmpty ? nil : context, coordinate: nil)
        }
        // Keep native completion objects only for recent suggestions, including concurrently open forms.
        let expiredCount = max(0, completionOrder.count - max(maximumCachedCompletions, candidates.count))
        for id in completionOrder.prefix(expiredCount) { completions[id] = nil }
        completionOrder.removeFirst(expiredCount)
        let ranked = candidates.enumerated().sorted { lhs, rhs in
            let left = Self.matchRank(name: lhs.element.name, query: query)
            let right = Self.matchRank(name: rhs.element.name, query: query)
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
        // Full search recognizes localized names and exonyms that autocomplete can omit.
        return cities + ranked.filter { candidate in
            !cities.contains { city in
                Self.normalized(city.name) == Self.normalized(candidate.name)
                    && ((city.country != nil && Self.normalized(candidate.address ?? "").contains(Self.normalized(city.country ?? "")))
                        || (candidate.address?.isEmpty == false
                            && Self.normalized(city.address ?? "").contains(Self.normalized(candidate.address ?? ""))))
            }
        }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "uk_UA"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matchRank(name: String, query: String) -> Int {
        let name = normalized(String(name.split(separator: ",", maxSplits: 1).first ?? Substring(name)))
        let query = normalized(query)
        if name == query { return 0 }
        return name.hasPrefix(query) ? 1 : 2
    }

    private func searchCities(query: String) async throws -> [LocationCandidate] {
        guard query.count >= 3 else { return [] }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .address
        request.region = MKCoordinateRegion(MKMapRect.world)
        request.regionPriority = .default
        // No administrative filter here: a city may be classified differently across countries.
        let search = MKLocalSearch(request: request)
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
        try Task.checkCancellation()
        return response.mapItems.compactMap { item in
            guard let name = item.name, let city = item.addressRepresentations?.cityName else { return nil }
            let normalizedName = Self.normalized(name)
            let normalizedCity = Self.normalized(city)
            // Street and POI names differ from their containing city; retain only city-level hits.
            guard normalizedName == normalizedCity || normalizedCity.hasSuffix(", " + normalizedName) else { return nil }
            let coordinate = GeographicCoordinate(latitude: item.location.coordinate.latitude, longitude: item.location.coordinate.longitude)
            guard coordinate.isValid else { return nil }
            let country = item.addressRepresentations?.regionName
            let displayContext = item.addressRepresentations?.cityWithContext(.full)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var context = displayContext.isEmpty ? name : displayContext
            if let country, !Self.normalized(context).contains(Self.normalized(country)) {
                context += ", " + country
            }
            return LocationCandidate(
                id: UUID(), name: name, country: country,
                address: context, coordinate: coordinate
            )
        }
    }

    func resolve(_ candidate: LocationCandidate) async throws -> LocationCandidate {
        try Task.checkCancellation()
        if candidate.coordinate?.isValid == true { return candidate }
        guard let completion = completions[candidate.id] else { throw LocationSearchError.suggestionExpired }
        let request = MKLocalSearch.Request(completion: completion)
        request.resultTypes = .address
        request.addressFilter = MKAddressFilter(including: [.locality, .administrativeArea, .subAdministrativeArea])
        let search = MKLocalSearch(request: request)
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
        try Task.checkCancellation()
        guard let item = response.mapItems.first else { throw LocationSearchError.locationUnavailable }
        let coordinate = GeographicCoordinate(
            latitude: item.location.coordinate.latitude,
            longitude: item.location.coordinate.longitude
        )
        guard coordinate.isValid else { throw LocationSearchError.locationUnavailable }
        return LocationCandidate(
            id: candidate.id,
            name: candidate.name,
            country: item.addressRepresentations?.regionName,
            address: candidate.address ?? item.address?.shortAddress,
            coordinate: coordinate
        )
    }
}

@MainActor
private final class MapKitCompletionRequest: NSObject, @preconcurrency MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var continuation: CheckedContinuation<[MKLocalSearchCompletion], Error>?

    func search(query: String) async throws -> [MKLocalSearchCompletion] {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                completer.resultTypes = .address
                completer.addressFilter = MKAddressFilter(including: [.locality, .administrativeArea, .subAdministrativeArea])
                completer.region = MKCoordinateRegion(MKMapRect.world)
                completer.regionPriority = .default
                completer.delegate = self
                completer.queryFragment = query
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        finish(.success(completer.results))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<[MKLocalSearchCompletion], Error>) {
        let pending = continuation
        self.continuation = nil
        completer.delegate = nil
        completer.cancel()
        pending?.resume(with: result)
    }
}
