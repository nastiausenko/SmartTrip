import Foundation

struct LocationCandidate: Identifiable {
    let id: UUID
    let name: String
    let country: String?
    let address: String?
    /// Autocomplete suggestions receive coordinates only after selection.
    let coordinate: GeographicCoordinate?
}

@MainActor
protocol LocationSearchService {
    func search(query: String) async throws -> [LocationCandidate]
    func resolve(_ candidate: LocationCandidate) async throws -> LocationCandidate
}

extension LocationSearchService {
    func resolve(_ candidate: LocationCandidate) async throws -> LocationCandidate {
        try Task.checkCancellation()
        guard candidate.coordinate?.isValid == true else {
            throw LocationSearchError.locationUnavailable
        }
        return candidate
    }
}

enum LocationSearchError: LocalizedError {
    case suggestionExpired
    case locationUnavailable

    var errorDescription: String? {
        switch self {
        case .suggestionExpired: L10n.text("This suggestion is no longer available. Search again.")
        case .locationUnavailable: L10n.text("Couldn't get coordinates for this location. Choose another result.")
        }
    }
}
