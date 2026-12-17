import Foundation
import Observation

@MainActor
@Observable
final class AccommodationViewModel {
    private(set) var accommodation: Accommodation?
    private(set) var results: [LocationCandidate] = []
    private(set) var isSearching = false
    private(set) var hasSearched = false
    var searchError: String?
    var errorMessage: String?
    var query = ""
    var name = ""
    var address = ""
    private var coordinate: GeographicCoordinate?
    private var editingID = UUID()
    private var searchRevision = UUID()
    private let tripID: UUID
    private let destinationID: UUID

    init(tripID: UUID, destinationID: UUID) {
        self.tripID = tripID
        self.destinationID = destinationID
    }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && coordinate?.isValid == true
    }

    func load(using repository: any AccommodationRepository) {
        do {
            accommodation = try repository.accommodation(tripID: tripID, destinationID: destinationID)
            errorMessage = nil
        } catch { errorMessage = L10n.error(error) }
    }

    func beginEditing() {
        editingID = accommodation?.id ?? UUID()
        name = accommodation?.name ?? ""
        address = accommodation?.address ?? ""
        coordinate = accommodation?.coordinate
        query = ""
        cancelSearch()
        hasSearched = false
        searchError = nil
        errorMessage = nil
    }

    func select(_ candidate: LocationCandidate) {
        guard let point = candidate.coordinate, point.isValid else {
            return
        }
        cancelSearch()
        name = candidate.name
        address = candidate.address ?? ""
        coordinate = point
        query = ""
        hasSearched = false
        searchError = nil
    }

    func search(using service: any AccommodationSearchService, near center: GeographicCoordinate?) async {
        cancelSearch()
        hasSearched = false
        searchError = nil
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return
        }
        guard let center, center.isValid else {
            searchError = L10n.text("Set the destination's city location before searching for accommodation.")
            return
        }
        let revision = searchRevision
        isSearching = true
        defer {
            if searchRevision == revision {
                isSearching = false
            }
        }
        do {
            try await Task.sleep(for: .milliseconds(300))
            let found = try await service.search(query: text, near: center)
            try Task.checkCancellation()
            guard revision == searchRevision,
                  query.trimmingCharacters(in: .whitespacesAndNewlines) == text
            else {
                return
            }
            results = found
            hasSearched = true
        } catch is CancellationError {}
        catch {
            guard revision == searchRevision, !Task.isCancelled else {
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

    func save(using repository: any AccommodationRepository) -> Bool {
        guard let coordinate else {
            return false
        }
        let value = Accommodation(
            id: editingID,
            destinationID: destinationID,
            name: name,
            address: address,
            coordinate: coordinate,
        )
        do {
            try repository.saveAccommodation(value, tripID: tripID)
            accommodation = try repository.accommodation(tripID: tripID, destinationID: destinationID)
            errorMessage = nil
            return true
        } catch {
            errorMessage = L10n.error(error)
            return false
        }
    }

    func delete(using repository: any AccommodationRepository) -> Bool {
        do {
            try repository.deleteAccommodation(tripID: tripID, destinationID: destinationID)
            accommodation = nil
            errorMessage = nil
            return true
        } catch {
            errorMessage = L10n.error(error)
            return false
        }
    }
}
