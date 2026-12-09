import CoreLocation
import Foundation
import Observation

@MainActor
@Observable
final class PlacesViewModel {
    var searchRadius: Double = 10000
    var sortOption: PlaceSortOption = .priority

    private let tripID: UUID
    private let destinationID: UUID

    private(set) var savedPlaces: [SavedPlace] = []
    private(set) var results: [PlaceCandidate] = []

    private(set) var isSearching = false
    private(set) var hasSearched = false

    var searchError: String?
    var errorMessage: String?

    // Explore filters
    var searchText = ""
    var searchCategories: Set<PlaceCategory> = []
    var searchTags: Set<String> = []

    // Saved filters
    var savedSearchText = ""
    var savedCategories: Set<PlaceCategory> = []
    var savedPriorities: Set<PlacePriority> = []
    var savedTags: Set<String> = []

    private var enrichment: any PlaceEnrichmentRepository?
    private var nameLanguage: String?
    private var localizedNames: [String: String] = [:]
    func localized(_ name: String, coordinate: GeographicCoordinate) -> String {
        enrichment?.cachedName(
            for: PlaceEnrichmentQuery(name: name, kind: .place, coordinate: coordinate),
            language: nameLanguage ?? "en",
        ) ?? localizedNames["\(name)|\(coordinate)"] ?? name
    }

    func localize(using repository: any PlaceEnrichmentRepository?, language: String) async {
        guard let repository else {
            return
        }
        enrichment = repository
        if nameLanguage != language {
            localizedNames.removeAll(); nameLanguage = language
        }
        let queries = results
            .map { PlaceEnrichmentQuery(name: $0.name, kind: .place, coordinate: $0.coordinate) } + savedPlaces
            .map { .savedPlace($0) }
        for start in stride(from: 0, to: queries.count, by: 20) {
            let chunk = Array(queries[start ..< min(start + 20, queries.count)])
            guard !Task.isCancelled, let names = try? await repository.localizedNames(chunk, language: language),
                  !Task.isCancelled, nameLanguage == language
            else {
                return
            }
            for (index, name) in names where chunk.indices.contains(index) {
                if let coordinate = chunk[index]
                    .coordinate
                {
                    localizedNames["\(chunk[index].name)|\(coordinate)"] = name
                }
            }
        }
    }

    private var searchRevision = UUID()

    init(tripID: UUID, destinationID: UUID) {
        self.tripID = tripID
        self.destinationID = destinationID
    }

    func load(using repository: any PlacesRepository) {
        do {
            savedPlaces = try repository.fetchPlaces(tripID: tripID, destinationID: destinationID)
            errorMessage = nil
        } catch {
            errorMessage = L10n.error(error)
        }
    }

    func search(
        using service: any PlaceSearchService,
        near center: GeographicCoordinate?,
    ) async {
        cancelSearch()

        hasSearched = false
        searchError = nil

        guard let center, center.isValid else {
            searchError = L10n.text("Set the destination's city location before searching for places.")
            return
        }

        let query = PlaceSearchQuery(
            text: searchText,
            categories: searchCategories,
            tags: searchTags,
            center: center,
            radiusMeters: searchRadius,
        )

        let revision = searchRevision
        isSearching = true

        defer {
            if searchRevision == revision {
                isSearching = false
            }
        }

        do {
            try await Task.sleep(for: .milliseconds(350))
            let found = try await service.search(query)
            try Task.checkCancellation()

            guard searchRevision == revision,
                  searchText == query.text,
                  searchCategories == query.categories,
                  searchTags == query.tags,
                  searchRadius == query.radiusMeters
            else {
                return
            }

            results = found
            hasSearched = true
        } catch is CancellationError {
            // Search was cancelled.
        } catch {
            guard searchRevision == revision, !Task.isCancelled else {
                return
            }

            searchError = L10n.error(error)
        }
    }

    func cancelSearch() {
        searchRevision = UUID()
        results = []
        isSearching = false
    }

    var filteredSavedPlaces: [SavedPlace] {
        let text = normalized(savedSearchText)
        let selectedTags = Set(savedTags.map { normalized($0) })

        return savedPlaces
            .filter { place in
                savedCategories.isEmpty ||
                    savedCategories.contains(place.category)
            }
            .filter { place in
                savedPriorities.isEmpty ||
                    savedPriorities.contains(place.priority)
            }
            .filter { place in
                let tags = Set(place.tags.map { normalized($0) })
                return selectedTags.isSubset(of: tags)
            }
            .filter { place in
                guard !text.isEmpty else {
                    return true
                }

                let searchableValues = [
                    place.name,
                    localized(place.name, coordinate: place.coordinate),
                    place.address ?? "",
                ] + place.tags

                return searchableValues.contains {
                    normalized($0).contains(text)
                }
            }
    }

    func sortedSavedPlaces(near origin: GeographicCoordinate?) -> [SavedPlace] {
        filteredSavedPlaces.sorted { lhs, rhs in
            switch sortOption {
            case .priority:
                let left = priorityRank(lhs.priority)
                let right = priorityRank(rhs.priority)

                if left != right {
                    return left < right
                }

            case .distance:
                if let origin {
                    let left = distance(from: origin, to: lhs.coordinate)
                    let right = distance(from: origin, to: rhs.coordinate)

                    if left != right {
                        return left < right
                    }
                }

            case .name:
                break
            }

            let comparison = lhs.name.localizedStandardCompare(rhs.name)

            if comparison == .orderedSame {
                return lhs.id.uuidString < rhs.id.uuidString
            }

            return comparison == .orderedAscending
        }
    }

    func count(for priority: PlacePriority) -> Int {
        savedPlaces.filter { $0.priority == priority }.count
    }

    @discardableResult
    func updatePriority(
        _ priority: PlacePriority,
        for place: SavedPlace,
        using repository: any PlacesRepository,
    ) -> Bool {
        var updated = place
        updated.priority = priority

        return update(updated, using: repository)
    }

    private func priorityRank(_ priority: PlacePriority) -> Int {
        switch priority {
        case .mustVisit: 0
        case .wantToVisit: 1
        case .optional: 2
        }
    }

    private func normalized(_ text: String) -> String {
        text
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: L10n.locale,
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var availableTags: [String] {
        var seen = Set<String>()

        return savedPlaces
            .flatMap(\.tags)
            .filter { seen.insert(normalized($0)).inserted }
            .sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
    }

    func isSaved(_ candidate: PlaceCandidate) -> Bool { savedPlace(matching: candidate) != nil }

    func savedPlace(matching candidate: PlaceCandidate) -> SavedPlace? {
        savedPlaces.first { place in
            if let candidateID = candidate.providerPlaceID, let savedID = place.providerPlaceID {
                return candidateID == savedID
            }

            guard normalized(place.name) == normalized(candidate.name) else {
                return false
            }

            return distance(from: place.coordinate, to: candidate.coordinate) <= 30
        }
    }

    @discardableResult
    func save(
        _ candidate: PlaceCandidate,
        priority: PlacePriority = .wantToVisit,
        tags: [String] = [],
        using repository: any PlacesRepository,
    ) -> Bool {
        guard !isSaved(candidate) else {
            errorMessage = PlaceError.duplicatePlace.localizedDescription
            return false
        }

        let place = SavedPlace(
            destinationID: destinationID,
            name: candidate.name,
            address: candidate.address,
            coordinate: candidate.coordinate,
            category: candidate.category,
            priority: priority,
            tags: tags,
            providerPlaceID: candidate.providerPlaceID,
        )

        return persist(place, using: repository)
    }

    @discardableResult
    func update(_ place: SavedPlace, using repository: any PlacesRepository) -> Bool {
        guard place.destinationID == destinationID,
              savedPlaces.contains(where: { $0.id == place.id })
        else {
            errorMessage = PlaceError.placeNotFound.localizedDescription
            return false
        }

        return persist(place, using: repository)
    }

    private func persist(_ place: SavedPlace, using repository: any PlacesRepository) -> Bool {
        do {
            try repository.savePlace(place, tripID: tripID)
        } catch {
            errorMessage = L10n.error(error)
            return false
        }

        load(using: repository)
        return true
    }

    @discardableResult
    func delete(_ place: SavedPlace, using repository: any PlacesRepository) -> Bool {
        do {
            try repository.deletePlace(id: place.id, tripID: tripID, destinationID: destinationID)
        } catch {
            errorMessage = L10n.error(error)
            return false
        }

        load(using: repository)
        return true
    }

    func distance(from origin: GeographicCoordinate, to destination: GeographicCoordinate) -> Double {
        let start = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        let end = CLLocation(latitude: destination.latitude, longitude: destination.longitude)
        return start.distance(from: end)
    }
}

enum PlaceSortOption: String, CaseIterable, Identifiable {
    case priority = "Priority"
    case distance = "Distance"
    case name = "Name"

    var id: String { rawValue }
}
