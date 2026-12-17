import Observation
import SwiftUI

@MainActor @Observable final class ItinerarySelectionModel {
    private(set) var selected: [ItineraryItem] = []
    func isSelected(_ item: ItineraryItem) -> Bool { selected.contains { $0.referencesSamePlace(as: item) } }
    func toggle(_ item: ItineraryItem) {
        if isSelected(item) {
            selected.removeAll { $0.referencesSamePlace(as: item) }
        } else {
            selected.append(item)
        }
    }

    func item(for place: SavedPlace) -> ItineraryItem {
        ItineraryItem(
            savedPlaceID: place.id,
            title: place.name,
            placeCoordinate: place.coordinate,
            placeCategory: place.category,
            providerPlaceID: place.providerPlaceID,
        )
    }

    func item(for candidate: PlaceCandidate, saved: SavedPlace?) -> ItineraryItem {
        if let saved {
            return item(for: saved)
        }
        return ItineraryItem(
            title: candidate.name,
            placeCoordinate: candidate.coordinate,
            placeCategory: candidate.category,
            providerPlaceID: candidate.providerPlaceID,
        )
    }
}

private enum ActivitiesTab: String, CaseIterable { case saved = "Saved places", search = "Search" }
struct ItineraryActivitiesPicker: View {
    let tripID: UUID
    let destination: DestinationPlan
    let day: ItineraryDay
    let repository: any ItineraryRepository
    let onSave: () -> Void
    let fallbackImage: UIImage?
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @Environment(\.placesRepository) private var placesRepository
    @Environment(\.placeSearchService) private var searchService
    @Environment(\.dismiss) private var dismiss
    @State private var places: PlacesViewModel
    @State private var selection = ItinerarySelectionModel()
    @State private var tab = ActivitiesTab.saved
    @State private var error: String?
    @State private var retry = 0
    init(
        tripID: UUID,
        destination: DestinationPlan,
        day: ItineraryDay,
        repository: any ItineraryRepository,
        fallbackImage: UIImage? = nil,
        onSave: @escaping () -> Void,
    ) {
        self.fallbackImage = fallbackImage
        self.tripID = tripID; self.destination = destination; self.day = day; self.repository = repository; self
            .onSave = onSave
        _places = State(initialValue: PlacesViewModel(tripID: tripID, destinationID: destination.id))
    }

    private var destinationPhoto: PlacePhoto? {
        guard let photos = enrichment?.cachedPhotos(for: .destinationName(destination)) else { return nil }
        return photos.primary ?? photos.additional.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Text(L10n.text("Add activities")).font(.title2.bold())
                    Text(WeatherDisplay.date(day.date, weekday: true) + ", " + WeatherDisplay.date(
                        day.date,
                        weekday: false,
                    )).foregroundStyle(TripStyle.secondary)
                    TripSegmentedControl(options: ActivitiesTab.allCases, selection: $tab, shadow: .raised) { L10n.text($0.rawValue) }
                    .overlay { Capsule().strokeBorder(.white.opacity(0.95), lineWidth: 1) }
                    SearchBar(
                        placeholder: L10n.text("Search places"),
                        text: tab == .saved ? $places.savedSearchText : $places.searchText,
                        background: .white,
                    )
                    if tab == .saved {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                PlaceFilterChip(
                                    title: L10n.text("All"),
                                    usesSoftSelection: true,
                                    isSelected: places.savedPriorities.isEmpty,
                                ) { places.savedPriorities = [] }
                                ForEach(PlacePriority.allCases) { priority in
                                    PlaceFilterChip(
                                        title: priority.title,
                                        systemImage: priority.systemImage,
                                        accentColor: priority.color,
                                        usesSoftSelection: true,
                                        isSelected: places.savedPriorities.contains(priority),
                                    ) {
                                        places.savedPriorities = [priority]
                                    }
                                }
                            }
                        }
                        ForEach(places.filteredSavedPlaces) { place in
                            let item = selection.item(for: place)
                            Button { selection.toggle(item) } label: {
                                PlaceCard(
                                    name: place.name,
                                    address: place.address,
                                    category: place.category,
                                    priority: place.priority,
                                    isSelected: selection.isSelected(item),
                                    nameQuery: .savedPlace(place),
                                )
                            }.buttonStyle(.plain).accessibilityAddTraits(selection.isSelected(item) ? .isSelected : [])
                        }
                        if places.filteredSavedPlaces
                            .isEmpty
                        {
                            Text(L10n.text("No matching saved places")).foregroundStyle(TripStyle.secondary)
                        }
                    } else {
                        if places.isSearching {
                            ProgressView(L10n.text("Finding places…"))
                        }
                        if let message = places.searchError {
                            Text(message); Button(L10n.text("Retry")) { retry += 1 }
                        }
                        if searchService == nil {
                            Text(L10n.text("Search unavailable"))
                        }
                        ForEach(places.results) { candidate in
                            let saved = places.savedPlace(matching: candidate)
                            let item = selection.item(for: candidate, saved: saved)
                            Button { selection.toggle(item) } label: {
                                PlaceCard(
                                    name: candidate.name,
                                    address: candidate.address,
                                    category: candidate.category,
                                    priority: saved?.priority,
                                    isSelected: selection.isSelected(item),
                                    nameQuery: PlaceEnrichmentQuery(
                                        name: candidate.name,
                                        kind: .place,
                                        coordinate: candidate.coordinate,
                                        reference: candidate.providerPlaceID.map { .mapKitPlace($0) },
                                    ),
                                )
                            }.buttonStyle(.plain).accessibilityAddTraits(selection.isSelected(item) ? .isSelected : [])
                        }
                        if places.hasSearched,
                           places.results
                               .isEmpty
                        {
                            Text(L10n.text("No places found")).foregroundStyle(TripStyle.secondary)
                        }
                    }
                    if let message = error ?? places
                        .errorMessage
                    {
                        Text(message).foregroundStyle(.orange).font(.caption)
                    }
                }.padding(24)
            }.background(CornerPhotoBackground(photo: destinationPhoto, fallbackImage: fallbackImage))
            .foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
                .toolbar { Button(L10n.text("Cancel")) { dismiss() } }
                .safeAreaInset(edge: .bottom) {
                    Button(L10n.format("Add activities (%@)", String(describing: selection.selected.count))) {
                        do {
                            try repository
                                .addItineraryItems(selection.selected, day: day, tripID: tripID); onSave(); dismiss()
                        } catch { self.error = L10n.error(error) }
                    }.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 54).background(
                        TripStyle.blue,
                        in: Capsule(),
                    ).tripShadow().disabled(selection.selected.isEmpty).opacity(selection.selected.isEmpty ? 0.5 : 1).padding(
                        .horizontal,
                        24,
                    ).padding(.vertical, 12).background(TripStyle.background)
                }
        }
        .onAppear {
            if let placesRepository {
                places.load(using: placesRepository)
            }
        }
        .task(id: "\(tab.rawValue):\(places.searchText):\(retry)") {
            if tab == .search, let searchService {
                await places.search(
                    using: searchService,
                    near: destination.coordinate,
                )
            }
        }.onDisappear { places.cancelSearch() }
    }
}
