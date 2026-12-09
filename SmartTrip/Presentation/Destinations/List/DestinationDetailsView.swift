import SwiftUI

struct DestinationDetailsView: View {
    @State private var geographicNames = GeographicNamesModel()
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var model: DestinationsViewModel
    @Environment(\.weatherService) private var weatherService
    @State private var weatherModel = DestinationWeatherModel()
    @State private var weatherRetry = UUID()
    @State private var showEdit = false
    @State private var showDelete = false
    @State private var showAccommodationEditor = false
    @State private var showDeleteAccommodation = false
    @State private var accommodationModel: AccommodationViewModel
    @Environment(\.accommodationRepository) private var accommodationRepository
    @Environment(\.accommodationSearchService) private var accommodationSearchService
    @Environment(\.placesRepository) private var placesRepository
    @Environment(\.placeSearchService) private var placeSearchService

    @State private var savedPlacesCount: Int?
    @State private var savedPlaces: [SavedPlace] = []
    private let tripCoverImage: UIImage?
    let destinationID: UUID
    let repository: any TripRepository
    let locationSearchService: any LocationSearchService
    let onChange: () -> Void

    init(
        trip: TripPlan,
        destinationID: UUID,
        repository: any TripRepository,
        locationSearchService: any LocationSearchService,
        onSaveTrip: @escaping (TripPlan) throws -> Void,
        onChange: @escaping () -> Void,
    ) {
        _model = State(initialValue: DestinationsViewModel(trip: trip, onSave: onSaveTrip))
        _accommodationModel = State(initialValue: AccommodationViewModel(tripID: trip.id, destinationID: destinationID))
        tripCoverImage = trip.coverPhotoData.flatMap { UIImage(data: $0) }
            ?? trip.coverAssetName.flatMap { UIImage(named: $0) }
        self.destinationID = destinationID
        self.repository = repository
        self.locationSearchService = locationSearchService
        self.onChange = onChange
    }

    private var destination: DestinationPlan? {
        model.trip.destinations.first { $0.id == destinationID }
    }

    private var destinationPhoto: PlacePhoto? {
        guard let destination,
              let photos = enrichment?.cachedPhotos(for: .destinationName(destination)) else { return nil }
        return photos.primary ?? photos.additional.first
    }

    var body: some View {
        ScrollView {
            if let destination {
                VStack(alignment: .leading, spacing: 14) {
                    summary(destination)
                    TripRouteMap(
                        destinations: [destination],
                        showsRoute: false,
                        accommodation: accommodationModel.accommodation,
                        places: savedPlaces,
                        showsFrame: false,
                        height: 148,
                    )
                    DestinationItineraryCard(
                        destination: destination,
                        tripID: model.trip.id,
                        weatherModel: weatherModel,
                        retryWeather: {
                            weatherRetry = UUID()
                        },
                        onEditDates: {
                            showEdit = true
                        },
                        fallbackImage: tripCoverImage,
                    )
                    .task(
                        id: DestinationWeatherRequest(
                            coordinate: destination.coordinate,
                            arrival: destination.arrivalDate,
                            departure: destination.departureDate,
                            retry: weatherRetry,
                        ),
                    ) {
                        await weatherModel.load(
                            destination: destination,
                            service: weatherService,
                        )
                    }
                    planningCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            } else {
                ContentUnavailableView(L10n.text("Destination unavailable"), systemImage: "mappin.slash")
            }
        }
        .background(alignment: .top) {
            CornerPhotoBackground(photo: destinationPhoto, fallbackImage: tripCoverImage)
        }
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .task(id: "\(destination.hashValue):\(locale.identifier)") {
            await geographicNames.load(
                destination.map { [.destinationName($0)] } ?? [],
                language: locale.language.languageCode?.identifier ?? "en",
                repository: enrichment,
            )
        }
        .onAppear {
            model.reload(using: repository)
            if let accommodationRepository {
                accommodationModel.load(using: accommodationRepository)
            }
            reloadPlaces()
        }
        .sheet(isPresented: $showAccommodationEditor) {
            if let accommodationRepository, let accommodationSearchService {
                AccommodationEditorView(
                    model: accommodationModel,
                    repository: accommodationRepository,
                    searchService: accommodationSearchService,
                    destinationCoordinate: destination?.coordinate,
                    onSave: onChange,
                    destination: destination,
                    fallbackImage: tripCoverImage,
                )
            }
        }
        .confirmationDialog(
            L10n.text("Delete accommodation?"),
            isPresented: $showDeleteAccommodation,
            titleVisibility: .visible,
        ) {
            Button(L10n.text("Delete"), role: .destructive) {
                if let accommodationRepository, accommodationModel.delete(using: accommodationRepository) {
                    onChange()
                }
            }.foregroundStyle(.red).tint(.red)
            Button(L10n.text("Cancel"), role: .cancel) {}
        }
        .alert(L10n.text("Couldn't update accommodation"), isPresented: Binding(
            get: { accommodationModel.errorMessage != nil && !showAccommodationEditor },
            set: {
                if !$0 {
                    accommodationModel.errorMessage = nil
                }
            },
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(accommodationModel.errorMessage ?? "") }
        .sheet(isPresented: $showEdit) {
            if let destination {
                AddDestinationView(searchService: locationSearchService, destination: destination, trip: model.trip) {
                    try model.saveDestination($0)
                    model.reload(using: repository)
                    onChange()
                }
            }
        }
        .confirmationDialog(L10n.text("Delete destination?"), isPresented: $showDelete, titleVisibility: .visible) {
            Button(L10n.text("Delete"), role: .destructive) {
                if model.deleteDestination(id: destinationID) {
                    onChange()
                    dismiss()
                }
            }.foregroundStyle(.red).tint(.red)
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.format(
                "Delete %@ from this trip? Its saved places and itinerary will also be deleted.",
                String(describing: destination?.name ?? L10n.text("this destination")),
            ))
        }
        .alert(L10n.text("Couldn't update destination"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: {
                if !$0 {
                    model.errorMessage = nil
                }
            },
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
    }

    private var header: some View {
        TripPageHeader {
            if destination != nil {
                Menu {
                    Button(L10n.text("Edit"), systemImage: "pencil") { showEdit = true }
                    Button(L10n.text("Delete"), systemImage: "trash", role: .destructive) { showDelete = true }
                        .foregroundStyle(.red).tint(.red)
                } label: {
                    TripHeaderIcon(systemName: "ellipsis")
                }
                .accessibilityLabel(L10n.text("Destination actions"))
            }
        }
    }

    private func summary(_ destination: DestinationPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    cityName(geographicNames.name(.destinationName(destination))).fixedSize()
                    if let country = destination.country, !country.isEmpty {
                        Text("·").font(TripStyle.pageSubtitleFont).foregroundStyle(TripStyle.ink)
                    }
                    country(destination.country).fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    cityName(geographicNames.name(.destinationName(destination)))
                    country(destination.country)
                }
            }
            if destination.arrivalDate != nil || destination.departureDate != nil {
                Label(staySummary(destination), systemImage: "calendar")
                    .font(TripStyle.pageMetadataFont)
                    .foregroundStyle(TripStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.bottom, 4)
    }

    private func cityName(_ name: String) -> some View {
        Text(name).font(TripStyle.pageTitleFont)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func country(_ country: String?) -> some View {
        if let country, !country.isEmpty {
            Text(L10n.countryName(country))
                .font(TripStyle.pageSubtitleFont).foregroundStyle(TripStyle.ink)
        }
    }

    private func staySummary(_ destination: DestinationPlan) -> String {
        let dates = TripDateFormatting.range(start: destination.arrivalDate, end: destination.departureDate)
        guard let days = TripSchedule().days(startDate: destination.arrivalDate, endDate: destination.departureDate)
        else {
            return dates
        }
        return "\(dates) · \(days) \(days == 1 ? "day" : "days")"
    }

    private func placeholderRow(_ title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 14) {
            sectionIcon(icon)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var planningCard: some View {
        VStack(spacing: 0) {
            if let destination {
                placesCard(destination).padding(.vertical, 16)
                Divider().overlay(TripStyle.panel)
            }
            HStack(spacing: 14) {
                sectionIcon("bed.double")
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("Accommodation")).font(.system(size: 15, weight: .semibold))
                    Text(accommodationModel.accommodation?.name ?? L10n.text("Not added"))
                        .font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                    if let accommodation = accommodationModel.accommodation {
                        Text(accommodation.address).font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if accommodationModel.accommodation != nil {
                    Menu {
                        Button(L10n.text("Edit"), systemImage: "pencil", action: editAccommodation)
                        Button(L10n.text("Delete"), systemImage: "trash", role: .destructive) {
                            showDeleteAccommodation = true
                        }.foregroundStyle(.red).tint(.red)
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }.accessibilityLabel(L10n.text("Accommodation actions"))
                } else {
                    Button(action: editAccommodation) {
                        Image(systemName: "plus").frame(width: 44, height: 44)
                    }.accessibilityLabel(L10n.text("Add accommodation"))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard accommodationRepository != nil, accommodationSearchService != nil else { return }
                editAccommodation()
            }
            .disabled(accommodationRepository == nil || accommodationSearchService == nil)
            .padding(.vertical, 16)
            Divider().overlay(TripStyle.panel)
            NavigationLink {
                ChecklistsView(tripID: model.trip.id, repository: repository, initialDestinationID: destinationID) {
                    model.reload(using: repository)
                    onChange()
                }
            } label: { checklistRow }
                .buttonStyle(.plain)
                .padding(.vertical, 16)
            Divider().overlay(TripStyle.panel)
            BudgetNavigationCard(trip: model.trip, destinationID: destinationID, isEmbedded: true)
                .padding(.vertical, 16)
            Divider().overlay(TripStyle.panel)
            placeholderRow(L10n.text("Notes"), subtitle: L10n.text("No notes yet"), icon: "note.text")
                .padding(.vertical, 16)
        }
        .padding(.horizontal, 16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
    }

    private func editAccommodation() {
        accommodationModel.beginEditing()
        showAccommodationEditor = true
    }

    private var checklistRow: some View {
        let items = model.checklistItems(for: destinationID)
        let done = items.filter(\.isCompleted).count
        let progress = items.isEmpty ? 0 : Double(done) / Double(items.count)
        return HStack(spacing: 14) {
            sectionIcon("checkmark.circle")
            VStack(alignment: .leading, spacing: 7) {
                Text(L10n.text("Checklists")).font(.system(size: 15, weight: .semibold))
                if items.isEmpty {
                    Text(L10n.text("No items yet")).font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                } else {
                    Text(L10n.format("%@ of %@ items", String(describing: done), String(describing: items.count)))
                        .font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                    HStack(spacing: 10) {
                        ProgressView(value: progress)
                        Text(progress.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)))
                            .font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(TripStyle.secondary)
        }
    }

    private func sectionIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 23))
            .foregroundStyle(TripStyle.blue).frame(width: 26)
    }

    @ViewBuilder
    private func placesCard(_ destination: DestinationPlan) -> some View {
        if let placesRepository, let placeSearchService {
            NavigationLink {
                PlacesView(
                    tripID: model.trip.id,
                    destination: destination,
                    accommodation: accommodationModel.accommodation,
                    repository: placesRepository,
                    searchService: placeSearchService,
                    tripCoverAssetName: model.trip.coverAssetName,
                    tripCoverPhotoData: model.trip.coverPhotoData,
                ) {
                    reloadPlaces()
                    onChange()
                }
            } label: {
                placesRow
            }
            .buttonStyle(.plain)
        } else {
            placesRow
                .opacity(0.5)
        }
    }

    private var placesRow: some View {
        HStack(spacing: 14) {
            sectionIcon("mappin.and.ellipse")

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text("Places"))
                    .font(.system(size: 15, weight: .semibold))

                Text(placesSubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(TripStyle.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TripStyle.secondary)
        }
    }

    private var placesSubtitle: String {
        guard let count = savedPlacesCount else {
            return L10n.text("Explore and save places")
        }

        switch count {
        case 0: return L10n.text("No places saved")
        default: return L10n.count("%lld saved places", count)
        }
    }

    private func reloadPlaces() {
        guard let placesRepository else {
            savedPlacesCount = nil
            return
        }

        do {
            savedPlaces = try placesRepository.fetchPlaces(tripID: model.trip.id, destinationID: destinationID)
            savedPlacesCount = savedPlaces.count
        } catch {
            savedPlacesCount = nil
        }
    }
}
