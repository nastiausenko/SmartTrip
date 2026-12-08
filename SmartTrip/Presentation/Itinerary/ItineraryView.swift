import SwiftUI

private struct ItineraryDirectionsKey: EnvironmentKey { static let defaultValue: (any ItineraryDirectionsService)? = nil }
private struct ItineraryRepositoryKey: EnvironmentKey { static let defaultValue: (any ItineraryRepository)? = nil }
extension EnvironmentValues {
    var itineraryDirectionsService: (any ItineraryDirectionsService)? {
        get { self[ItineraryDirectionsKey.self] }
        set { self[ItineraryDirectionsKey.self] = newValue }
    }
    var itineraryRepository: (any ItineraryRepository)? {
        get { self[ItineraryRepositoryKey.self] }
        set { self[ItineraryRepositoryKey.self] = newValue }
    }
}

struct DestinationItineraryCard: View {
    let destination: DestinationPlan
    let tripID: UUID
    let weatherModel: DestinationWeatherModel
    let retryWeather: () -> Void
    @Environment(\.itineraryRepository) private var repository
    @State private var model = ItineraryViewModel()
    @State private var route: String?
    @Environment(\.itineraryGenerationService) private var generationService
    @State private var optimization: ItineraryOptimizationViewModel?
    @State private var showWeather = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Itinerary", systemImage: "calendar").font(.headline)
                Spacer()
                Button { showWeather = true } label: { Label("Weather", systemImage: "cloud.sun") }
                    .font(.caption).disabled(weatherModel.weather == nil)
            }
            if let error = model.error {
                Text(error).font(.caption).foregroundStyle(.orange)
                Button("Retry itinerary", action: load).font(.caption)
            }
            Text("\(model.plannedDays) of \(model.dates.count) days planned")
                .font(.caption).foregroundStyle(TripStyle.secondary)
            ProgressView(value: model.dates.isEmpty ? 0 : Double(model.plannedDays) / Double(model.dates.count))
            if model.allDates.isEmpty { Text("Set arrival and departure dates to plan your stay.").font(.callout).foregroundStyle(TripStyle.secondary) }
            else {
                PlanningDayStrip(model: model, weather: weatherModel.weather) { route = $0 }
            }
            PlanningWeatherStatus(model: weatherModel, retry: retryWeather)
            PlanningAction(title: "Plan with AI", symbol: "sparkles", action: openOptimization)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
        .tint(TripStyle.blue)
        .onAppear(perform: load)
        .onChange(of: destination) { load() }
        .navigationDestination(item: $route) { date in
            ItineraryView(destination: destination, tripID: tripID, initialDate: date, weatherModel: weatherModel)
        }
        .sheet(item: $optimization) { optimization in
            ItineraryOptimizationSheet(destination: destination, selectedDate: model.dates.contains(model.selectedDate ?? "") ? model.selectedDate : nil, onApplied: load, model: optimization)
        }
        .sheet(isPresented: $showWeather) { PlanningWeatherSheet(model: weatherModel, name: destination.name) }
    }
    private func openOptimization() {
        let date = model.dates.contains(model.selectedDate ?? "") ? model.selectedDate : nil
        optimization = ItineraryOptimizationViewModel(tripID: tripID, destinationID: destination.id, timeZoneID: model.savedDays.first?.timeZoneID ?? TimeZone.current.identifier, selectedDate: date, scope: .entireStay, service: generationService, repository: repository)
    }
    private func load() { model.load(destination: destination, tripID: tripID, repository: repository) }
}

private struct ItineraryActivityDraft: Identifiable {
    let id = UUID()
    let item: ItineraryItem?
}

struct ItineraryView: View {
    let destination: DestinationPlan
    let tripID: UUID
    let initialDate: String
    let weatherModel: DestinationWeatherModel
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
    @State private var showWeather = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Itinerary").font(.system(size: 27, weight: .bold))
                Label([destination.name, destination.country].compactMap { $0 }.joined(separator: ", "), systemImage: "mappin.circle")
                Label(TripDateFormatting.range(start: destination.arrivalDate, end: destination.departureDate), systemImage: "calendar")
                    .font(.subheadline).foregroundStyle(TripStyle.secondary)
                if let error = model.error {
                    Text(error).foregroundStyle(.orange)
                    Button("Retry itinerary") { load() }
                }
                if model.allDates.isEmpty {
                    itineraryMap
                    ContentUnavailableView("Stay dates not set", systemImage: "calendar", description: Text("Set destination dates to see your itinerary."))
                } else {
                    PlanningDayStrip(model: model, weather: weatherModel.weather) { model.selectedDate = $0 }
                        .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 20))
                    itineraryMap
                    PlanningWeatherStatus(model: weatherModel) { Task { await weatherModel.load(destination: destination, service: weatherService) } }
                    if let date = model.selectedDate, !model.dates.contains(date) {
                        Label("Outside current stay dates. Your plan has been preserved.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    }
                    timeline
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Day notes", systemImage: "note.text").font(.headline)
                        Text(model.selectedDay?.notes.isEmpty == false ? model.selectedDay?.notes ?? "" : "No notes for this day")
                            .font(.subheadline).foregroundStyle(TripStyle.secondary)
                    }.onTapGesture { showNotes = true }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.white, in: RoundedRectangle(cornerRadius: 20))
                    PlanningAction(title: "Optimize with AI", symbol: "sparkles", action: openOptimization)
                }
            }.padding(16).padding(.bottom, 20)
        }
        .background(TripStyle.background.ignoresSafeArea()).foregroundStyle(TripStyle.ink).tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top) {
            HStack { Button { dismiss() } label: { Image(systemName: "arrow.left").frame(width: 44, height: 44) }.accessibilityLabel("Back"); Spacer(); Button { showWeather = true } label: { Image(systemName: "cloud.sun").frame(width: 44, height: 44) }.disabled(weatherModel.weather == nil).accessibilityLabel("Detailed weather") }
                .padding(.horizontal, 12).background(TripStyle.background)
        }
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .onAppear { if model.selectedDate == nil { model.selectedDate = initialDate }; load() }
        .task {
            if weatherModel.weather == nil && !weatherModel.isLoading {
                await weatherModel.load(destination: destination, service: weatherService)
            }
        }
        .task(id: planning.routePoints(day: model.selectedDay, destination: destination)) {
            await planning.calculate(points: planning.routePoints(day: model.selectedDay, destination: destination), service: directionsService)
        }
        .sheet(item: $activityDraft) { draft in
            if let repository, let day = currentDay {
                if draft.item == nil {
                    ItineraryActivitiesPicker(tripID: tripID, destination: destination, day: day, repository: repository, onSave: load)
                } else {
                    ItineraryActivityEditor(tripID: tripID, destination: destination, day: day, item: draft.item, repository: repository, onSave: load)
                }
            }
        }
        .sheet(isPresented: $showNotes) {
            if let repository, let day = currentDay {
                ItineraryNotesEditor(notes: day.notes) { notes in try repository.saveItineraryNotes(notes, day: day, tripID: tripID); load() }
            }
        }
        .alert("Itinerary", isPresented: Binding(get: { actionError != nil || planning.error != nil }, set: { if !$0 { actionError = nil; planning.error = nil } })) { Button("OK") {} } message: { Text(actionError ?? planning.error ?? "") }
        .sheet(item: $optimization) { optimization in
            ItineraryOptimizationSheet(destination: destination, selectedDate: model.dates.contains(model.selectedDate ?? "") ? model.selectedDate : nil, onApplied: load, model: optimization)
        }
        .sheet(isPresented: $showWeather) { PlanningWeatherSheet(model: weatherModel, name: destination.name) }
    }
    private func openOptimization() {
        let date = model.dates.contains(model.selectedDate ?? "") ? model.selectedDate : nil
        optimization = ItineraryOptimizationViewModel(tripID: tripID, destinationID: destination.id, timeZoneID: model.savedDays.first?.timeZoneID ?? TimeZone.current.identifier, selectedDate: date, scope: date == nil ? .entireStay : .selectedDay, service: generationService, repository: repository)
    }
    private func load() {
        model.load(destination: destination, tripID: tripID, repository: repository)
        planning.load(tripID: tripID, destinationID: destination.id, placesRepository: placesRepository, accommodationRepository: accommodationRepository)
    }
    private var currentDay: ItineraryDay? {
        guard let date = model.selectedDate else { return nil }
        return model.selectedDay ?? ItineraryDay(destinationID: destination.id, date: date, timeZoneID: model.savedDays.first?.timeZoneID ?? TimeZone.current.identifier)
    }
    private func perform(_ action: () throws -> Void) { do { try action(); load() } catch { actionError = error.localizedDescription } }
    private var itineraryMap: some View {
        VStack(spacing: 8) {
            TripRouteMap(destinations: [destination], showsRoute: false, accommodation: planning.accommodation, itineraryStops: planning.stops(for: model.selectedDay), routePaths: planning.route?.paths ?? [], alwaysShowsMap: true)
            HStack {
                Label(planning.route.map { Measurement(value: $0.distanceMeters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)) } ?? "—", systemImage: "figure.walk")
                Spacer()
                Label(planning.route.map { model.duration(Int($0.travelSeconds / 60)) } ?? "—", systemImage: "clock")
                Spacer()
                Label(planning.route == nil ? "—" : "\(model.selectedDay?.items.count ?? 0)", systemImage: "mappin")
            }.font(.caption).foregroundStyle(TripStyle.secondary).padding(12).background(TripStyle.panel, in: Capsule())
            if planning.stops(for: model.selectedDay).count < (model.selectedDay?.items.count ?? 0) { Text("Some activities have no location. A complete route is unavailable.").font(.caption).foregroundStyle(TripStyle.secondary) }
            if let message = planning.routeMessage { Text(message).font(.caption).foregroundStyle(TripStyle.secondary) }
        }
    }
    private var timeline: some View {
        VStack(alignment: .leading, spacing: 0) {
            let items = model.selectedDay?.items.sorted { $0.sortIndex < $1.sortIndex } ?? []
            if items.isEmpty {
                Text("No activities planned for this day").font(.callout).foregroundStyle(TripStyle.secondary).frame(maxWidth: .infinity).padding(.vertical, 20)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                HStack(alignment: .top, spacing: 14) {
                    ItineraryTimelineRow(item: item, category: planning.places.first { $0.id == item.savedPlaceID }?.category ?? item.placeCategory, isLast: index == items.count - 1, photoQuery: planning.places.first { $0.id == item.savedPlaceID }.map { .savedPlace($0) })
                    Menu {
                        Button("Edit", systemImage: "pencil") { activityDraft = ItineraryActivityDraft(item: item) }
                        if let repository, let day = currentDay {
                            Button("Move up", systemImage: "arrow.up") { perform { try repository.moveItineraryItem(id: item.id, from: day, to: day, index: max(0, index - 1), tripID: tripID) } }.disabled(index == 0)
                            Button("Move down", systemImage: "arrow.down") { perform { try repository.moveItineraryItem(id: item.id, from: day, to: day, index: index + 1, tripID: tripID) } }.disabled(index == items.count - 1)
                            Menu("Move to day") {
                                ForEach(model.dates.filter { $0 != day.date }, id: \.self) { date in
                                    Button(WeatherDisplay.date(date, weekday: false)) {
                                        let target = ItineraryDay(destinationID: destination.id, date: date, timeZoneID: day.timeZoneID)
                                        perform { try repository.moveItineraryItem(id: item.id, from: day, to: target, index: model.savedDays.first { $0.date == date }?.items.count ?? 0, tripID: tripID) }
                                    }
                                }
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) { perform { try repository.deleteItineraryItem(id: item.id, day: day, tripID: tripID) } }
                        }
                    } label: { Image(systemName: "ellipsis").frame(width: 32, height: 44) }.accessibilityLabel("Activity actions")
                }.padding(.vertical, 8)
            }
            Button { activityDraft = ItineraryActivityDraft(item: nil) } label: { Label("Add activities", systemImage: "plus").font(.headline).frame(maxWidth: .infinity).padding(14).background(TripStyle.panel, in: Capsule()) }.buttonStyle(.plain).disabled(repository == nil || currentDay == nil)
        }.padding(16).frame(maxWidth: .infinity).background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct PlanningAction: View {
    let title: String
    let symbol: String
    var action: (() -> Void)? = nil
    var body: some View {
        Button { action?() } label: {
            Label(title, systemImage: symbol).font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(TripStyle.panel, in: Capsule())
        }.buttonStyle(.plain).foregroundStyle(TripStyle.blue).disabled(action == nil)
    }
}
struct PlanningWeatherStatus: View {
    let model: DestinationWeatherModel
    let retry: () -> Void
    var body: some View {
        if model.isLoading { ProgressView("Loading weather…").font(.caption) }
        else if let message = model.message {
            HStack { Text(message).font(.caption); if model.canRetry { Button("Retry weather", action: retry).font(.caption) } }.foregroundStyle(TripStyle.secondary)
        } else if let weather = model.weather, !weather.issues.isEmpty {
            Text("Some weather data is unavailable. Planning remains available.").font(.caption).foregroundStyle(TripStyle.secondary)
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
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            } else { ContentUnavailableView("Weather unavailable", systemImage: "cloud.slash") }
        }
    }
}
