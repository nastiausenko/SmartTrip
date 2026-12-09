import SwiftUI

extension EnvironmentValues {
    @Entry var itineraryDirectionsService: any ItineraryDirectionsService?

    @Entry var itineraryRepository: any ItineraryRepository? = nil
}

private struct ItineraryCardRoute: Hashable {
    let date: String?
}

struct DestinationItineraryCard: View {
    let destination: DestinationPlan
    let tripID: UUID
    let weatherModel: DestinationWeatherModel
    let retryWeather: () -> Void

    var onEditDates: (() -> Void)?
    var fallbackImage: UIImage? = nil

    @Environment(\.itineraryRepository)
    private var repository

    @Environment(\.itineraryGenerationService)
    private var generationService

    @State private var model = ItineraryViewModel()
    @State private var route: ItineraryCardRoute?
    @State private var optimization: ItineraryOptimizationViewModel?
    @State private var showWeather = false

    private var hasStayDates: Bool {
        !model.dates.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if let error = model.error {
                errorContent(error)
            }

            if model.allDates.isEmpty {
                emptyState
            } else {
                PlanningDayStrip(
                    model: model,
                    weather: weatherModel.weather,
                ) { date in
                    model.selectedDate = date
                    route = ItineraryCardRoute(date: date)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            .white,
            in: RoundedRectangle(cornerRadius: 20),
        ).tripShadow(.weather)
        .tint(TripStyle.blue)
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture { route = ItineraryCardRoute(date: nil) }
        .onAppear(perform: load)
        .onChange(of: destination) {
            load()
        }
        .navigationDestination(item: $route) { route in
            ItineraryView(
                destination: destination,
                tripID: tripID,
                initialDate: route.date,
                weatherModel: weatherModel,
                fallbackImage: fallbackImage,
            )
        }
        .sheet(item: $optimization) { optimization in
            ItineraryOptimizationSheet(
                destination: destination,
                selectedDate: model.dates.contains(
                    model.selectedDate ?? "",
                ) ? model.selectedDate : nil,
                onApplied: load,
                model: optimization,
            )
        }
        .sheet(isPresented: $showWeather) {
            PlanningWeatherSheet(
                model: weatherModel,
                name: destination.name,
            )
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Label(L10n.text("Itinerary"), systemImage: "calendar")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(TripStyle.ink)

            if hasStayDates {
                plannedDaysBadge
            }

            Spacer(minLength: 4)

            weatherButton

            aiButton
        }
    }

    private var plannedDaysBadge: some View {
        Text("\(model.plannedDays)/\(model.dates.count)")
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(
                model.plannedDays == model.dates.count
                    ? TripStyle.blue
                    : TripStyle.secondary,
            )
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(TripStyle.panel, in: Capsule())
            .accessibilityLabel(
                L10n.format(
                    "%@ of %@ days planned",
                    String(describing: model.plannedDays),
                    String(describing: model.dates.count),
                ),
            )
    }

    // MARK: - Weather button

    private var weatherButton: some View {
        Button {
            if weatherModel.weather != nil {
                showWeather = true
            } else if weatherModel.canRetry {
                retryWeather()
            }
        } label: {
            Group {
                if weatherModel.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else if weatherModel.weather != nil {
                    WeatherIcon(condition: 1, size: 23)
                } else {
                    Image(systemName: "cloud.sun")
                        .font(.system(size: 23))
                        .foregroundStyle(TripStyle.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .background(
                TripStyle.weatherGradient,
                in: RoundedRectangle(cornerRadius: 12),
            )
            .contentShape(
                RoundedRectangle(cornerRadius: 12),
            )
        }
        .buttonStyle(.plain)
        .disabled(
            weatherModel.isLoading ||
                (weatherModel.weather == nil && !weatherModel.canRetry),
        )
        .accessibilityLabel(
            weatherModel.weather != nil
                ? L10n.text("Detailed weather")
                : L10n.text("Retry weather"),
        )
    }

    // MARK: - AI button

    private var canOptimize: Bool {
        hasStayDates &&
            generationService != nil &&
            repository != nil
    }

    private var aiButton: some View {
        AIButton(accessibilityTitle: L10n.text("Plan with AI"), action: openOptimization)
            .disabled(!canOptimize)
            .opacity(canOptimize ? 1 : 0.45)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        HStack(spacing: 8) {
            Text(L10n.text("Stay dates not set"))
                .font(.system(size: 14))
                .foregroundStyle(TripStyle.secondary)

            Spacer(minLength: 0)

            if let onEditDates {
                Button(action: onEditDates) {
                    HStack(spacing: 5) {
                        Text(L10n.text("Set dates"))
                            .font(
                                .system(size: 14, weight: .medium),
                            )

                        Image(systemName: "chevron.right")
                            .font(
                                .system(size: 11, weight: .semibold),
                            )
                    }
                    .foregroundStyle(TripStyle.blue)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Error

    private func errorContent(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(error)
                .font(.caption)
                .foregroundStyle(.orange)

            Button(L10n.text("Retry itinerary"), action: load)
                .font(.caption)
        }
    }

    // MARK: - Actions

    private func openOptimization() {
        let date = model.dates.contains(model.selectedDate ?? "")
            ? model.selectedDate
            : nil

        optimization = ItineraryOptimizationViewModel(
            tripID: tripID,
            destinationID: destination.id,
            timeZoneID: model.savedDays.first?.timeZoneID
                ?? TimeZone.current.identifier,
            selectedDate: date,
            scope: .entireStay,
            service: generationService,
            repository: repository,
        )
    }

    private func load() {
        model.load(
            destination: destination,
            tripID: tripID,
            repository: repository,
            resetSelection: true,
        )
    }
}

private struct ItineraryActivityDraft: Identifiable {
    let id = UUID()
    let item: ItineraryItem?
}

struct ItineraryView: View {
    let destination: DestinationPlan
    let tripID: UUID
    let initialDate: String?
    let weatherModel: DestinationWeatherModel
    var fallbackImage: UIImage? = nil
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @Environment(\.itineraryRepository) private var repository
    @Environment(\.weatherService) private var weatherService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.placesRepository) private var placesRepository
    @Environment(\.accommodationRepository) private var accommodationRepository
    @Environment(\.itineraryDirectionsService) private var directionsService
    @State private var planning = ItineraryPlanningModel()
    @State private var activityDraft: ItineraryActivityDraft?
    @State private var showNotes = false
    @State private var actionError: String?
    @State private var model = ItineraryViewModel()
    @Environment(\.itineraryGenerationService) private var generationService
    @State private var optimization: ItineraryOptimizationViewModel?
    private var canOptimize: Bool {
        generationService != nil && repository != nil && !model.dates.isEmpty
    }

    private var destinationPhoto: PlacePhoto? {
        guard let photos = enrichment?.cachedPhotos(for: .destinationName(destination)) else { return nil }
        return photos.primary ?? photos.additional.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.text("Itinerary")).font(.system(size: 27, weight: .bold))
                Label { GeographicName(query: .destinationName(destination)) } icon: {
                    Image(systemName: "mappin.circle")
                }
                Label(
                    TripDateFormatting.range(start: destination.arrivalDate, end: destination.departureDate),
                    systemImage: "calendar",
                )
                .font(.subheadline).foregroundStyle(TripStyle.secondary)
                if let error = model.error {
                    Text(error).foregroundStyle(.orange)
                    Button(L10n.text("Retry itinerary")) { load() }
                }
                if model.allDates.isEmpty {
                    itineraryMap
                    ContentUnavailableView(
                        L10n.text("Stay dates not set"),
                        systemImage: "calendar",
                        description: Text(L10n.text("Set destination dates to see your itinerary.")),
                    )
                } else {
                    PlanningDayStrip(model: model, weather: weatherModel.weather) { model.selectedDate = $0 }
                        .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow(.weather)
                    itineraryMap
                    PlanningWeatherStatus(model: weatherModel) { Task { await weatherModel.load(
                        destination: destination,
                        service: weatherService,
                    ) } }
                    if let date = model.selectedDate, !model.dates.contains(date) {
                        Label(
                            L10n.text("Outside current stay dates. Your plan has been preserved."),
                            systemImage: "exclamationmark.triangle",
                        ).font(.caption).foregroundStyle(.orange)
                    }
                    timeline
                    VStack(alignment: .leading, spacing: 12) {
                        Label(L10n.text("Day notes"), systemImage: "note.text").font(.headline)
                        Text(
                            model.selectedDay?.notes.isEmpty == false ? model.selectedDay?.notes ?? "" : L10n
                                .text("No notes for this day"),
                        )
                        .font(.subheadline).foregroundStyle(TripStyle.secondary)
                    }.onTapGesture { showNotes = true }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            .white,
                            in: RoundedRectangle(cornerRadius: 20),
                        ).tripShadow()
                }
            }.padding(16).padding(.bottom, 20)
        }
        .background(alignment: .top) {
            CornerPhotoBackground(photo: destinationPhoto, fallbackImage: fallbackImage)
        }
        .foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            TripPageHeader { EmptyView() }
        }
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .onAppear {
            if model.selectedDate == nil {
                model.selectedDate = initialDate
            }; load()
        }
        .task {
            if weatherModel.weather == nil, !weatherModel.isLoading {
                await weatherModel.load(destination: destination, service: weatherService)
            }
        }
        .task(id: planning.routePoints(day: model.selectedDay, destination: destination)) {
            await planning.calculate(
                points: planning.routePoints(day: model.selectedDay, destination: destination),
                service: directionsService,
            )
        }
        .sheet(item: $activityDraft) { draft in
            if let repository, let day = currentDay {
                if draft.item == nil {
                    ItineraryActivitiesPicker(
                        tripID: tripID,
                        destination: destination,
                        day: day,
                        repository: repository,
                        fallbackImage: fallbackImage,
                        onSave: load,
                    )
                } else {
                    ItineraryActivityEditor(
                        tripID: tripID,
                        destination: destination,
                        day: day,
                        item: draft.item,
                        repository: repository,
                        onSave: load,
                    )
                }
            }
        }
        .sheet(isPresented: $showNotes) {
            if let repository, let day = currentDay {
                ItineraryNotesEditor(notes: day.notes) { notes in try repository.saveItineraryNotes(
                    notes,
                    day: day,
                    tripID: tripID,
                ); load() }
            }
        }
        .alert(
            L10n.text("Itinerary"),
            isPresented: Binding(
                get: { actionError != nil || planning.error != nil },
                set: {
                    if !$0 {
                        actionError = nil; planning.error = nil
                    }
                },
            ),
        ) { Button("OK") {} } message: { Text(actionError ?? planning.error ?? "") }
        .sheet(item: $optimization) { optimization in
            ItineraryOptimizationSheet(
                destination: destination,
                selectedDate: model.dates.contains(model.selectedDate ?? "") ? model.selectedDate : nil,
                onApplied: load,
                model: optimization,
            )
        }
    }

    private func openOptimization() {
        let date = model.dates.contains(model.selectedDate ?? "") ? model.selectedDate : nil
        optimization = ItineraryOptimizationViewModel(
            tripID: tripID,
            destinationID: destination.id,
            timeZoneID: model.savedDays.first?.timeZoneID ?? TimeZone.current.identifier,
            selectedDate: date,
            scope: date == nil ? .entireStay : .selectedDay,
            service: generationService,
            repository: repository,
        )
    }

    private func load() {
        model.load(destination: destination, tripID: tripID, repository: repository)
        planning.load(
            tripID: tripID,
            destinationID: destination.id,
            placesRepository: placesRepository,
            accommodationRepository: accommodationRepository,
        )
    }

    private var currentDay: ItineraryDay? {
        guard let date = model.selectedDate else {
            return nil
        }
        return model.selectedDay ?? ItineraryDay(
            destinationID: destination.id,
            date: date,
            timeZoneID: model.savedDays.first?.timeZoneID ?? TimeZone.current.identifier,
        )
    }

    private func perform(_ action: () throws -> Void) {
        do { try action(); load() } catch { actionError = L10n.error(error) }
    }

    private var itineraryMap: some View {
        VStack(spacing: 8) {
            TripRouteMap(
                destinations: [destination],
                showsRoute: false,
                accommodation: planning.accommodation,
                itineraryStops: planning.stops(for: model.selectedDay),
                routePaths: planning.route?.paths ?? [],
                alwaysShowsMap: true,
            )
            HStack {
                Label(
                    planning.route
                        .map { Measurement(value: $0.distanceMeters, unit: UnitLength.meters).formatted(.measurement(
                            width: .abbreviated,
                            usage: .road,
                        ).locale(L10n.locale)) } ?? "—",
                    systemImage: "figure.walk",
                )
                Spacer()
                Label(planning.route.map { model.duration(Int($0.travelSeconds / 60)) } ?? "—", systemImage: "clock")
                Spacer()
                Label(planning.route == nil ? "—" : "\(model.selectedDay?.items.count ?? 0)", systemImage: "mappin")
            }
            .font(.caption)
            .foregroundStyle(TripStyle.secondary)
            .padding(12)
            .background(TripStyle.panel, in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.95), lineWidth: 1) }
            .tripShadow(.raised)
            if planning.stops(for: model.selectedDay)
                .count <
                (model.selectedDay?.items.count ?? 0)
            {
                Text(L10n.text("Some activities have no location. A complete route is unavailable.")).font(.caption)
                    .foregroundStyle(TripStyle.secondary)
            }
            if let message = planning.routeMessage {
                Text(message).font(.caption).foregroundStyle(TripStyle.secondary)
            }
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.text("Activities")).font(.headline)
                Spacer()
                AIButton(accessibilityTitle: L10n.text("Optimize with AI"), action: openOptimization)
                    .disabled(!canOptimize)
                    .opacity(canOptimize ? 1 : 0.45)
            }
            .padding(.bottom, 12)
            let items = model.selectedDay?.items.sorted { $0.sortIndex < $1.sortIndex } ?? []
            if items.isEmpty {
                Text(L10n.text("No activities planned for this day")).font(.callout)
                    .foregroundStyle(TripStyle.secondary).frame(maxWidth: .infinity).padding(
                        .vertical,
                        20,
                    )
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                HStack(alignment: .top, spacing: 14) {
                    ItineraryTimelineRow(
                        item: item,
                        category: planning.places.first { $0.id == item.savedPlaceID }?.category ?? item.placeCategory,
                        isLast: index == items.count - 1,
                    )
                    Menu {
                        Button(L10n.text("Edit"), systemImage: "pencil") {
                            activityDraft = ItineraryActivityDraft(item: item)
                        }
                        if let repository, let day = currentDay {
                            Button(L10n.text("Move up"), systemImage: "arrow.up") {
                                perform { try repository.moveItineraryItem(
                                    id: item.id,
                                    from: day,
                                    to: day,
                                    index: max(0, index - 1),
                                    tripID: tripID,
                                ) }
                            }.disabled(index == 0)
                            Button(L10n.text("Move down"), systemImage: "arrow.down") {
                                perform { try repository.moveItineraryItem(
                                    id: item.id,
                                    from: day,
                                    to: day,
                                    index: index + 1,
                                    tripID: tripID,
                                ) }
                            }.disabled(index == items.count - 1)
                            Menu(L10n.text("Move to day")) {
                                ForEach(model.dates.filter { $0 != day.date }, id: \.self) { date in
                                    Button(WeatherDisplay.date(date, weekday: false)) {
                                        let target = ItineraryDay(
                                            destinationID: destination.id,
                                            date: date,
                                            timeZoneID: day.timeZoneID,
                                        )
                                        perform { try repository.moveItineraryItem(
                                            id: item.id,
                                            from: day,
                                            to: target,
                                            index: model.savedDays.first { $0.date == date }?.items.count ?? 0,
                                            tripID: tripID,
                                        ) }
                                    }
                                }
                            }
                            Button(L10n.text("Delete"), systemImage: "trash", role: .destructive) {
                                perform { try repository.deleteItineraryItem(
                                    id: item.id,
                                    day: day,
                                    tripID: tripID,
                                ) }
                            }.foregroundStyle(.red).tint(.red)
                        }
                    } label: { Image(systemName: "ellipsis").frame(width: 32, height: 44) }
                        .accessibilityLabel(L10n.text("Activity actions"))
                }.padding(.vertical, 8)
            }
            Button { activityDraft = ItineraryActivityDraft(item: nil) } label: { Label(
                L10n.text("Add activities"),
                systemImage: "plus",
            ).font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity).padding(14)
                .background(TripStyle.blue, in: Capsule()).tripShadow() }
                .buttonStyle(.plain).disabled(repository == nil || currentDay == nil)
                .opacity(repository == nil || currentDay == nil ? 0.45 : 1)
        }.padding(16).frame(maxWidth: .infinity).background(.white, in: RoundedRectangle(cornerRadius: 20)).tripShadow()
    }
}

struct PlanningWeatherStatus: View {
    let model: DestinationWeatherModel
    let retry: () -> Void
    var body: some View {
        if model.isLoading {
            ProgressView(L10n.text("Loading weather…")).font(.caption)
        } else if let message = model.message {
            HStack {
                Text(message).font(.caption); if model
                    .canRetry
                {
                    Button(L10n.text("Retry weather"), action: retry).font(.caption)
                }
            }
            .foregroundStyle(TripStyle.secondary)
        } else if let weather = model.weather, !weather.issues.isEmpty {
            Text(L10n.text("Some weather data is unavailable. Planning remains available.")).font(.caption)
                .foregroundStyle(TripStyle.secondary)
        }
    }
}

struct PlanningWeatherSheet: View {
    let model: DestinationWeatherModel
    let name: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            if let weather = model.weather {
                WeatherDetailsView(weather: weather, destinationName: name)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("Done")) { dismiss() } } }
            } else {
                ContentUnavailableView(L10n.text("Weather unavailable"), systemImage: "cloud")
            }
        }
    }
}
