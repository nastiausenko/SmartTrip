import SwiftUI

struct DestinationDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: DestinationsViewModel
    @Environment(\.weatherService) private var weatherService
    @State private var weatherModel = DestinationWeatherModel()
    @State private var weatherRetry = UUID()
    @State private var showWeather = false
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
    let destinationID: UUID
    let repository: any TripRepository
    let locationSearchService: any LocationSearchService
    let onChange: () -> Void

    init(trip: TripPlan, destinationID: UUID, repository: any TripRepository,
         locationSearchService: any LocationSearchService,
         onSaveTrip: @escaping (TripPlan) throws -> Void, onChange: @escaping () -> Void) {
        _model = State(initialValue: DestinationsViewModel(trip: trip, onSave: onSaveTrip))
        _accommodationModel = State(initialValue: AccommodationViewModel(tripID: trip.id, destinationID: destinationID))
        self.destinationID = destinationID
        self.repository = repository
        self.locationSearchService = locationSearchService
        self.onChange = onChange
    }

    private var destination: DestinationPlan? {
        model.trip.destinations.first { $0.id == destinationID }
    }

    var body: some View {
        ScrollView {
            if let destination {
                VStack(alignment: .leading, spacing: 14) {
                    summary(destination)
                    TripRouteMap(destinations: [destination], showsRoute: false, accommodation: accommodationModel.accommodation, places: savedPlaces)
                    DestinationWeatherCard(destination: destination, model: weatherModel, onRetry: { weatherRetry = UUID() })
                        .contentShape(RoundedRectangle(cornerRadius: 20))
                        .onTapGesture { if weatherModel.weather != nil { showWeather = true } }
                        .task(id: DestinationWeatherRequest(coordinate: destination.coordinate, arrival: destination.arrivalDate, departure: destination.departureDate, retry: weatherRetry)) {
                            await weatherModel.load(destination: destination, service: weatherService)
                        }
                    itineraryCard
                    placesCard(destination)
                    planningCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            } else {
                ContentUnavailableView("Destination unavailable", systemImage: "mappin.slash")
            }
        }
        .background(TripStyle.background.ignoresSafeArea())
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .onAppear {
            model.reload(using: repository)
            if let accommodationRepository {
                accommodationModel.load(using: accommodationRepository)
            }
            reloadPlaces()
        }
        .sheet(isPresented: $showAccommodationEditor) {
            if let accommodationRepository, let accommodationSearchService {
                AccommodationEditorView(model: accommodationModel, repository: accommodationRepository,
                                        searchService: accommodationSearchService,
                                        destinationCoordinate: destination?.coordinate, onSave: onChange)
            }
        }
        .confirmationDialog("Delete accommodation?", isPresented: $showDeleteAccommodation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let accommodationRepository, accommodationModel.delete(using: accommodationRepository) { onChange() }
            }
            Button("Cancel", role: .cancel) { }
        }
        .alert("Couldn't update accommodation", isPresented: Binding(
            get: { accommodationModel.errorMessage != nil && !showAccommodationEditor },
            set: { if !$0 { accommodationModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: { Text(accommodationModel.errorMessage ?? "") }
        .navigationDestination(isPresented: $showWeather) {
            if let weather = weatherModel.weather {
                WeatherDetailsView(weather: weather, destinationName: destination?.name ?? "")
            }
        }
        .sheet(isPresented: $showEdit) {
            if let destination {
                AddDestinationView(searchService: locationSearchService, destination: destination, trip: model.trip) {
                    try model.saveDestination($0)
                    model.reload(using: repository)
                    onChange()
                }
            }
        }
        .confirmationDialog("Delete destination?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if model.deleteDestination(id: destinationID) {
                    onChange()
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Delete \(destination?.name ?? "this destination") from this trip? Its saved places will also be deleted.")
        }
        .alert("Couldn't update destination", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: { Text(model.errorMessage ?? "") }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "arrow.left").frame(width: 44, height: 44)
            }.accessibilityLabel("Back")
            Spacer()
            if destination != nil {
                Menu {
                    Button("Edit", systemImage: "pencil") { showEdit = true }
                    Button("Delete", systemImage: "trash", role: .destructive) { showDelete = true }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }.accessibilityLabel("Destination actions")
            }
        }
        .font(.system(size: 21))
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .background(TripStyle.background)
    }

    private func summary(_ destination: DestinationPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    cityName(destination.name).fixedSize()
                    country(destination.country).fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    cityName(destination.name)
                    country(destination.country)
                }
            }
            if destination.arrivalDate != nil || destination.departureDate != nil {
                Label(staySummary(destination), systemImage: "calendar")
                    .font(.system(size: 14))
                    .foregroundStyle(TripStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.bottom, 4)
    }

    private func cityName(_ name: String) -> some View {
        Text(name).font(.system(size: 27, weight: .bold))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func country(_ country: String?) -> some View {
        if let country, !country.isEmpty {
            Label(country, systemImage: "mappin.circle")
                .font(.system(size: 14)).foregroundStyle(TripStyle.secondary)
        }
    }

    private func staySummary(_ destination: DestinationPlan) -> String {
        let dates = TripDateFormatting.range(start: destination.arrivalDate, end: destination.departureDate)
        guard let days = TripSchedule().days(startDate: destination.arrivalDate, endDate: destination.departureDate) else { return dates }
        return "\(dates) · \(days) \(days == 1 ? "day" : "days")"
    }

    private var itineraryCard: some View {
        VStack(spacing: 16) {
            placeholderRow("Itinerary", subtitle: "No days planned", icon: "calendar")
            Button {} label: {
                Label("Plan with AI", systemImage: "sparkles")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TripStyle.blue)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .disabled(true)
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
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
            HStack(spacing: 14) {
                sectionIcon("bed.double")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Accommodation").font(.system(size: 15, weight: .semibold))
                    Text(accommodationModel.accommodation?.name ?? "Not added")
                        .font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                    if let accommodation = accommodationModel.accommodation {
                        Text(accommodation.address).font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if accommodationModel.accommodation != nil {
                    Menu {
                        Button("Edit", systemImage: "pencil", action: editAccommodation)
                        Button("Delete", systemImage: "trash", role: .destructive) { showDeleteAccommodation = true }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }.accessibilityLabel("Accommodation actions")
                } else {
                    Button(action: editAccommodation) {
                        Image(systemName: "plus").frame(width: 44, height: 44)
                    }.accessibilityLabel("Add accommodation")
                }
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
            placeholderRow("Budget", subtitle: "Not set", icon: "wallet.bifold")
                .padding(.vertical, 16)
            Divider().overlay(TripStyle.panel)
            placeholderRow("Notes", subtitle: "No notes yet", icon: "note.text")
                .padding(.vertical, 16)
        }
        .padding(.horizontal, 16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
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
                Text("Checklists").font(.system(size: 15, weight: .semibold))
                if items.isEmpty {
                    Text("No items yet").font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                } else {
                    Text("\(done) of \(items.count) items").font(.system(size: 12)).foregroundStyle(TripStyle.secondary)
                    HStack(spacing: 10) {
                        ProgressView(value: progress)
                        Text(progress.formatted(.percent.precision(.fractionLength(0))))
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
                    searchService: placeSearchService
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
                Text("Places")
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
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
    }

    private var placesSubtitle: String {
        guard let count = savedPlacesCount else {
            return "Explore and save places"
        }

        switch count {
        case 0: return "No places saved"
        case 1: return "1 saved place"
        default: return "\(count) saved places"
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
