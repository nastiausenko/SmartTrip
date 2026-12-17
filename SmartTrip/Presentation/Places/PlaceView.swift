import SwiftUI

private enum PlacesTab: String, CaseIterable {
    case explore = "Explore"
    case saved = "Saved"
}

private struct PlaceSearchRequest: Hashable {
    let text: String
    let categories: Set<PlaceCategory>
    let tags: Set<String>
    let center: GeographicCoordinate?
    let radius: Double
    let retry: Int
}

struct PlacesView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var model: PlacesViewModel
    @State private var selectedDetail: PlaceDetailsSelection?
    @Environment(\.placeImageLoader) private var imageLoader
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @Environment(\.locale) private var locale
    @State private var selectedTab: PlacesTab = .explore
    @State private var searchRetry = 0
    @State private var showsInterests = false

    let tripID: UUID
    @Environment(\.budgetRepository) private var budgetRepository
    @Environment(\.exchangeRateService) private var exchangeRateService
    @State private var estimatePlace: SavedPlace?

    let destination: DestinationPlan
    let accommodation: Accommodation?
    private let tripCoverImage: UIImage?
    let repository: any PlacesRepository
    let searchService: any PlaceSearchService
    let onChange: () -> Void

    private let interests = [
        "Architecture",
        "History",
        "Art",
        "Culture",
        "Nature",
        "Local food",
        "Photography",
        "Hidden gems",
        "Family friendly",
    ]

    init(
        tripID: UUID,
        destination: DestinationPlan,
        accommodation: Accommodation?,
        repository: any PlacesRepository,
        searchService: any PlaceSearchService,
        tripCoverAssetName: String? = nil,
        tripCoverPhotoData: Data? = nil,
        onChange: @escaping () -> Void,
    ) {
        self.tripID = tripID
        self.destination = destination
        self.accommodation = accommodation
        self.repository = repository
        self.searchService = searchService
        tripCoverImage = tripCoverPhotoData.flatMap { UIImage(data: $0) }
            ?? tripCoverAssetName.flatMap { UIImage(named: $0) }
        self.onChange = onChange

        _model = State(
            initialValue: PlacesViewModel(
                tripID: tripID,
                destinationID: destination.id,
            ),
        )
    }

    private var distanceOrigin: GeographicCoordinate? {
        accommodation?.coordinate ?? destination.coordinate
    }

    private var distanceReference: String {
        accommodation != nil ? L10n.text("accommodation") : L10n.text("city center")
    }

    private var searchRequest: PlaceSearchRequest {
        PlaceSearchRequest(
            text: model.searchText,
            categories: model.searchCategories,
            tags: model.searchTags,
            center: destination.coordinate,
            radius: model.searchRadius,
            retry: searchRetry,
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summary
                    .padding(.bottom, hasCoverPhoto ? 12 : 0)
                tabSelector

                switch selectedTab {
                case .explore:
                    exploreContent

                case .saved:
                    savedContent
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, hasCoverPhoto ? 24 : 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(alignment: .top) {
            CornerPhotoBackground(photo: destinationPhoto, fallbackImage: tripCoverImage)
        }
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            header
        }
        .preference(
            key: TripTabBarHiddenKey.self,
            value: true,
        )
        .onAppear {
            model.load(using: repository)
        }
        .sheet(
            item: $selectedDetail,
            onDismiss: { Task { await model.localize(
                using: enrichment,
                language: locale.language.languageCode?.identifier ?? "en",
            ) } },
        ) { PlaceDetailsSheet(selection: $0) }
        .task(id: "\(model.results.hashValue):\(model.savedPlaces.hashValue):\(locale.identifier)") {
            await model.localize(using: enrichment, language: locale.language.languageCode?.identifier ?? "en")
        }
        .sheet(item: $estimatePlace) { place in
            if let budgetRepository, let state = try? budgetRepository.fetchBudget(tripID: tripID) {
                ExpenseForm(
                    expense: state.expenses.first { $0.placeID == place.id },
                    base: state.currency,
                    destinationID: destination.id,
                    destinations: [destination],
                    places: model.savedPlaces,
                    exchange: exchangeRateService,
                    initialPlace: place,
                ) { expense in
                    do {
                        var current = try budgetRepository.fetchBudget(tripID: tripID)
                        current.expenses.removeAll { $0.id == expense.id }
                        current.expenses.append(expense)
                        try budgetRepository.saveBudget(current, tripID: tripID)
                        onChange()
                        return true
                    } catch { model.errorMessage = L10n.error(error); return false }
                }
            }
        }
        .alert(
            L10n.text("Couldn't update places"),
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: {
                    if !$0 {
                        model.errorMessage = nil
                    }
                },
            ),
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var destinationPhoto: PlacePhoto? {
        guard let photos = enrichment?.cachedPhotos(for: .destinationName(destination)) else { return nil }
        return photos.primary ?? photos.additional.first
    }

    private var hasCoverPhoto: Bool {
        (destinationPhoto != nil && imageLoader != nil) || tripCoverImage != nil
    }

    private var header: some View {
        TripPageHeader { EmptyView() }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("Places"))
                .font(.system(size: 27, weight: .bold))
                .foregroundStyle(TripStyle.ink)

            Label {
                HStack(spacing: 4) {
                    GeographicName(query: .destinationName(destination))
                    if let country = destination.country {
                        Text(", " + L10n.countryName(country))
                    }
                }
            } icon: {
                Image(systemName: "mappin.circle")
            }
            .font(.system(size: 14))
            .foregroundStyle(hasCoverPhoto ? TripStyle.ink.opacity(0.75) : TripStyle.secondary)
        }
    }

    private var tabSelector: some View {
        TripSegmentedControl(options: PlacesTab.allCases, selection: $selectedTab, shadow: .raised) { tab in
            tab == .saved ? L10n.format("Saved (%@)", String(describing: model.savedPlaces.count)) : L10n
                .text(tab.rawValue)
        }
        .overlay {
            Capsule().strokeBorder(.white.opacity(0.95), lineWidth: 1)
        }
    }

    private var exploreContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                SearchBar(placeholder: L10n.text("Search places"), text: $model.searchText)

                Button {
                    showsInterests = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 22))
                        .frame(width: 54, height: 54)
                        .background(
                            model.searchTags.isEmpty ? Color(uiColor: .secondarySystemGroupedBackground) : TripStyle
                                .blue.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 16),
                        ).tripShadow()
                }
                .accessibilityLabel(L10n.text("Filter interests"))
                .accessibilityValue(L10n.format("%@ selected", String(describing: model.searchTags.count)))
            }
            .sheet(isPresented: $showsInterests) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(interests, id: \.self) { interest in
                                interestChip(interest)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .navigationTitle(L10n.text("Interests"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L10n.text("Clear")) { model.searchTags.removeAll() }
                                .disabled(model.searchTags.isEmpty)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.text("Done")) { showsInterests = false }
                        }
                    }
                }
                .tint(TripStyle.blue)
                .presentationDetents([.medium, .large])
            }

            PlaceCategoryFilter(selection: $model.searchCategories)

            selectedInterests

            HStack {
                Text(
                    model.searchText.isEmpty &&
                        model.searchTags.isEmpty &&
                        model.searchCategories.isEmpty ? L10n.text("Recommended places") : L10n.text("Search results"),
                )
                .font(.system(size: 20, weight: .bold))

                Spacer()

                radiusMenu
            }

            exploreResults
        }
        .task(id: searchRequest) {
            await model.search(
                using: searchService,
                near: destination.coordinate,
            )
        }
        .onDisappear {
            model.cancelSearch()
        }
    }

    @ViewBuilder
    private var selectedInterests: some View {
        if !model.searchTags.isEmpty {
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(interests.filter { model.searchTags.contains($0) }, id: \.self) { interest in
                            interestChip(interest, removable: true)
                        }
                    }
                }
                .scrollIndicators(.hidden)

                Button(L10n.text("Clear")) { model.searchTags.removeAll() }
                    .font(.system(size: 13, weight: .medium))
            }
        }
    }

    private func interestChip(_ interest: String, removable: Bool = false) -> some View {
        let selected = model.searchTags.contains(interest)

        return Button {
            if selected {
                model.searchTags.remove(interest)
            } else {
                model.searchTags.insert(interest)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? TripStyle.blue : TripStyle.secondary)

                Text(L10n.text(interest)).fixedSize()
                if removable {
                    Image(systemName: "xmark")
                        .foregroundStyle(TripStyle.blue)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(TripStyle.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(selected ? TripStyle.blue.opacity(0.12) : TripStyle.panel, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var radiusMenu: some View {
        Menu {
            ForEach([2, 5, 10, 20, 30], id: \.self) { radius in
                Button {
                    model.searchRadius = Double(radius * 1000)
                } label: {
                    if model.searchRadius == Double(radius * 1000) {
                        Label(L10n.format("%@ km", String(describing: radius)), systemImage: "checkmark")
                    } else {
                        Text(L10n.format("%@ km", String(describing: radius)))
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "location")

                Text(Measurement(value: model.searchRadius / 1000, unit: UnitLength.kilometers).formatted(.measurement(
                    width: .abbreviated,
                    usage: .asProvided,
                ).locale(locale)))

                Image(systemName: "chevron.down")
                    .font(.system(size: 10))
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white, in: Capsule())
            .tripShadow()
        }
    }

    @ViewBuilder
    private var exploreResults: some View {
        if model.isSearching {
            ProgressView(L10n.text("Finding places…"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)

        } else if let error = model.searchError {
            ContentUnavailableView {
                Label(L10n.text("Couldn't find places"), systemImage: "magnifyingglass")
            } description: {
                Text(error)
            } actions: {
                Button(L10n.text("Try again")) {
                    searchRetry += 1
                }
            }

        } else if model.hasSearched, model.results.isEmpty {
            ContentUnavailableView(
                L10n.text("No places found"),
                systemImage: "mappin.slash",
                description: Text(L10n.text("Try another search or change your filters.")),
            )

        } else {
            LazyVStack(spacing: 10) {
                ForEach(model.results) { candidate in
                    PlaceCard(
                        name: model.localized(candidate.name, coordinate: candidate.coordinate),
                        address: candidate.address,
                        category: candidate.category,
                        distance: distance(to: candidate.coordinate),
                        distanceReference: distanceReference,
                        isSaved: model.isSaved(candidate),
                        onOpen: {
                            selectedDetail = PlaceDetailsSelection(
                                query: PlaceEnrichmentQuery(
                                    name: candidate.name,
                                    kind: .place,
                                    coordinate: candidate.coordinate,
                                    reference: candidate.providerPlaceID.map { .mapKitPlace($0) },
                                ),
                                address: candidate.address,
                                category: candidate.category,
                                save: { _ = model.save(candidate, using: repository); onChange() },
                                displayName: model.localized(candidate.name, coordinate: candidate.coordinate),
                            )
                        },
                        onAdd: {
                            if model.save(candidate, using: repository) {
                                onChange()
                            }
                        },
                        nameQuery: PlaceEnrichmentQuery(
                            name: candidate.name,
                            kind: .place,
                            coordinate: candidate.coordinate,
                            reference: candidate.providerPlaceID.map { .mapKitPlace($0) },
                        ),
                    )
                }
            }
        }
    }

    private func distance(to coordinate: GeographicCoordinate) -> Double? {
        guard let distanceOrigin else {
            return nil
        }

        return model.distance(from: distanceOrigin, to: coordinate)
    }

    private var savedContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            TripRouteMap(
                destinations: [destination],
                showsRoute: false,
                accommodation: accommodation,
                places: model.filteredSavedPlaces,
                onPlaceOpen: { display in
                    guard let original = model.savedPlaces.first(where: { $0.id == display.id }) else {
                        return
                    }
                    selectedDetail = PlaceDetailsSelection(
                        query: .savedPlace(original),
                        address: original.address,
                        category: original.category,
                        displayName: display.name,
                    )
                },
            )
            SearchBar(
                placeholder: L10n.text("Search in saved"),
                text: $model.savedSearchText,
            )

            priorityFilters

            HStack {
                sortMenu
                Spacer()
            }

            savedResults
        }
    }

    private var priorityFilters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                PlaceFilterChip(
                    title: L10n.text("All"),
                    usesSoftSelection: true,
                    isSelected: model.savedPriorities.isEmpty,
                ) {
                    model.savedPriorities.removeAll()
                }

                ForEach(PlacePriority.allCases) { priority in
                    PlaceFilterChip(
                        title: "\(priority.title) (\(model.count(for: priority)))",
                        systemImage: priority.systemImage,
                        accentColor: priority.color,
                        usesSoftSelection: true,
                        isSelected: model.savedPriorities.contains(priority),
                    ) {
                        model.savedPriorities = [priority]
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(PlaceSortOption.allCases) { option in
                Button {
                    model.sortOption = option
                } label: {
                    if model.sortOption == option {
                        Label(L10n.text(option.rawValue), systemImage: "checkmark")
                    } else {
                        Text(L10n.text(option.rawValue))
                    }
                }
                .disabled(option == .distance && distanceOrigin == nil)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.arrow.down")

                Text(L10n.format("Sort: %@", L10n.text(model.sortOption.rawValue)))

                Image(systemName: "chevron.down").font(.system(size: 11))
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(TripStyle.ink)
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
            .tripShadow()
        }
    }

    @ViewBuilder
    private var savedResults: some View {
        let places = model.sortedSavedPlaces(near: distanceOrigin)

        if model.savedPlaces.isEmpty {
            ContentUnavailableView {
                Label(L10n.text("No saved places"), systemImage: "bookmark")
            } description: {
                Text(L10n.text("Save places you would like to visit."))
            } actions: {
                Button(L10n.text("Explore places")) {
                    selectedTab = .explore
                }
            }

        } else if places.isEmpty {
            ContentUnavailableView(
                L10n.text("No matching places"),
                systemImage: "magnifyingglass",
                description: Text(L10n.text("Try changing your search or filters.")),
            )

        } else {
            LazyVStack(spacing: 10) {
                ForEach(places) { place in
                    PlaceCard(
                        name: model.localized(place.name, coordinate: place.coordinate),
                        address: place.address,
                        category: place.category,
                        distance: distance(to: place.coordinate),
                        distanceReference: distanceReference,
                        priority: place.priority,
                        tags: place.tags,
                        onOpen: { selectedDetail = PlaceDetailsSelection(
                            query: .savedPlace(place),
                            address: place.address,
                            category: place.category,
                            displayName: model.localized(place.name, coordinate: place.coordinate),
                        ) },
                        onPriorityChange: { priority in
                            if model.updatePriority(
                                priority,
                                for: place,
                                using: repository,
                            ) {
                                onChange()
                            }
                        },
                        nameQuery: .savedPlace(place),
                    )
                    .contextMenu {
                        if budgetRepository != nil {
                            Button(
                                L10n.text("Estimate visit cost"),
                                systemImage: "wallet.bifold",
                            ) { estimatePlace = place }
                        }
                        Button(L10n.text("Delete place"), systemImage: "trash", role: .destructive) {
                            if model.delete(place, using: repository) {
                                onChange()
                            }
                        }.foregroundStyle(.red).tint(.red)
                    }
                }
            }
        }
    }
}
