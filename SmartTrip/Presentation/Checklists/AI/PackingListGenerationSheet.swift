import SwiftUI

extension EnvironmentValues {
    @Entry var packingListGenerationService: any PackingListGenerationService?
}

struct PackingListGenerationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var model: PackingListGenerationViewModel
    let onAdded: (PackingListAdditionResult) -> Void
    @State private var showingReview = false
    @State private var openedDraft = false
    @ScaledMetric(relativeTo: .subheadline) private var chipWidth: CGFloat = 105

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    tripContext
                    activities
                    if case let .failure(message) = model.state {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityLabel(L10n.format("Generation failed. %@", String(describing: message)))
                    }
                }.padding(20)
            }
            .background(colorScheme == .dark ? Color(uiColor: .systemGroupedBackground) : TripStyle.background)
            .navigationTitle(L10n.text("Generate packing list"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("Close")) { model.cancel(); dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { generationActions }
            .navigationDestination(isPresented: $showingReview) { PackingListReviewView(
                model: model,
                onDone: { dismiss() },
            ) }
        }
        .tint(TripStyle.blue)
        .presentationDragIndicator(.visible)
        .onAppear {
            if !openedDraft {
                openedDraft = true; showingReview = model.draft != nil
            }
        }
        .onChange(of: model.state) { _, state in
            if state == .success {
                showingReview = true
            }
        }
        .onChange(of: model.saveResult) { _, result in
            if let result {
                onAdded(result)
            }
        }
        .onDisappear { model.cancel() }
    }

    private var tripContext: some View {
        let trip = model.contextTrip
        return VStack(alignment: .leading, spacing: 14) {
            Text(trip?.name ?? model.trip.name).font(.headline)
            if let trip, !trip.destinations.isEmpty {
                Label {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        ForEach(Array(trip.destinations.enumerated()), id: \.element.id) { index, destination in
                            GeographicName(query: .destinationName(destination))
                            if index < trip.destinations.count - 1 { Text("→") }
                        }
                    }
                } icon: {
                    Image(systemName: "mappin.and.ellipse")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            let schedule = TripSchedule(calendar: calendar)
            if let trip, let conflict = schedule.conflicts(in: trip).first {
                Label(L10n.error(conflict), systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            } else if let trip, let days = schedule.days(for: trip) {
                Label(L10n.count("%lld days", days), systemImage: "calendar")
            } else {
                Label(L10n.text("Duration not set"), systemImage: "calendar")
            }
            let canCheckWeather = (trip?.destinations ?? []).contains {
                $0.coordinate?.isValid == true && $0.arrivalDate != nil && $0.departureDate != nil
            }
            Label {
                Text(
                    canCheckWeather
                        ? L10n.text("Weather included when available")
                        : L10n.text("Continue without weather"),
                )
                .foregroundStyle(TripStyle.secondary)
            } icon: {
                if canCheckWeather {
                    WeatherIcon(condition: 1, size: 18)
                } else {
                    Image(systemName: "cloud.slash")
                        .font(.system(size: 18))
                        .foregroundStyle(TripStyle.secondary)
                }
            }
        }
        .font(.subheadline)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(
            colorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : .white,
            in: RoundedRectangle(cornerRadius: 20),
        ).tripShadow()
    }

    private var activities: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.text("Activities")).font(.headline)
                Text(L10n.text("Optional")).font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: chipWidth), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(PackingActivity.allCases, id: \.self) { activity in
                    let selected = model.activities.contains(activity)
                    Button {
                        if !model.activities.insert(activity).inserted {
                            model.activities.remove(activity)
                        }
                    } label: {
                        Text(activity.title).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity)
                            .foregroundStyle(selected ? .white : Color.primary)
                            .background(
                                selected ? TripStyle.blue : Color(uiColor: .secondarySystemGroupedBackground),
                                in: Capsule(),
                            ).tripShadow()
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    .disabled(model.isLoading)
                }
            }
        }
    }

    private var generationActions: some View {
        VStack(spacing: 12) {
            if model.isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L10n.text("Preparing your packing list…")).font(.subheadline)
                }.accessibilityElement(children: .combine)
                Button(L10n.text("Cancel generation"), action: model.cancel).frame(minHeight: 44)
            } else {
                Button {
                    if model.state == .success, !model.hasChangedActivities {
                        showingReview = true
                    } else {
                        generate()
                    }
                } label: {
                    Text(primaryTitle).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 10)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                if model.draft != nil {
                    if model.state == .success, !model.hasChangedActivities {
                        Button(L10n.text("Generate again"), action: generate).frame(minHeight: 44)
                    } else {
                        Button(L10n.text("Review previous draft")) { showingReview = true }.frame(minHeight: 44)
                    }
                }
            }
        }.padding(20).frame(maxWidth: .infinity).background(.bar)
    }

    private var primaryTitle: String {
        switch model.state {
        case .success: model.hasChangedActivities ? L10n.text("Generate packing list") : L10n
            .text("Review packing list")
        case .failure: L10n.text("Try again")
        default: L10n.text("Generate packing list")
        }
    }

    private func generate() {
        let language = locale.language.languageCode?.identifier ?? "en"
        model.generate(language: language, calendar: calendar)
    }
}

private extension PackingActivity {
    var title: String {
        switch self {
        case .walking: L10n.text("Walking")
        case .sightseeing: L10n.text("Sightseeing")
        case .hiking: L10n.text("Hiking")
        case .beach: L10n.text("Beach")
        case .swimming: L10n.text("Swimming")
        case .business: L10n.text("Business")
        case .sports: L10n.text("Sports")
        case .camping: L10n.text("Camping")
        case .skiing: L10n.text("Skiing")
        }
    }
}
