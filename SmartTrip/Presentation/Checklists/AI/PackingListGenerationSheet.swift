import SwiftUI

private struct PackingListServiceKey: EnvironmentKey {
    static let defaultValue: (any PackingListGenerationService)? = nil
}

extension EnvironmentValues {
    var packingListGenerationService: (any PackingListGenerationService)? {
        get { self[PackingListServiceKey.self] }
        set { self[PackingListServiceKey.self] = newValue }
    }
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
                    if case .failure(let message) = model.state {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityLabel("Generation failed. \(message)")
                    }
                }.padding(20)
            }
            .background(colorScheme == .dark ? Color(uiColor: .systemGroupedBackground) : TripStyle.background)
            .navigationTitle("Generate packing list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { model.cancel(); dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { generationActions }
            .navigationDestination(isPresented: $showingReview) { PackingListReviewView(model: model, onDone: { dismiss() }) }
        }
        .tint(TripStyle.blue)
        .presentationDragIndicator(.visible)
        .onAppear {
            if !openedDraft { openedDraft = true; showingReview = model.draft != nil }
        }
        .onChange(of: model.state) { _, state in
            if state == .success { showingReview = true }
        }
        .onChange(of: model.saveResult) { _, result in
            if let result { onAdded(result) }
        }
        .onDisappear { model.cancel() }
    }

    private var tripContext: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.trip.name).font(.headline)
            if !model.trip.destinations.isEmpty {
                Label(model.trip.destinations.map(\.name).joined(separator: " → "), systemImage: "mappin.and.ellipse")
                    .fixedSize(horizontal: false, vertical: true)
            }
            let schedule = TripSchedule(calendar: calendar)
            if let conflict = schedule.conflicts(in: model.trip).first {
                Label(conflict.localizedDescription, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            } else if let days = schedule.days(for: model.trip) {
                Label("\(days) days", systemImage: "calendar")
            } else {
                Label("Duration not set", systemImage: "calendar")
            }
            let canCheckWeather = model.trip.destinations.contains {
                $0.coordinate?.isValid == true && $0.arrivalDate != nil && $0.departureDate != nil
            }
            Label {
                Text(
                    canCheckWeather
                        ? "Weather included when available"
                        : "Continue without weather"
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
        .background(colorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : .white,
                    in: RoundedRectangle(cornerRadius: 20))
    }

    private var activities: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Activities").font(.headline)
                Text("Optional").font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: chipWidth), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(PackingActivity.allCases, id: \.self) { activity in
                    let selected = model.activities.contains(activity)
                    Button {
                        if !model.activities.insert(activity).inserted { model.activities.remove(activity) }
                    } label: {
                        Text(activity.title).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity)
                            .foregroundStyle(selected ? .white : Color.primary)
                            .background(selected ? TripStyle.blue : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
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
                    Text("Preparing your packing list…").font(.subheadline)
                }.accessibilityElement(children: .combine)
                Button("Cancel generation", action: model.cancel).frame(minHeight: 44)
            } else {
                Button {
                    if model.state == .success && !model.hasChangedActivities { showingReview = true }
                    else { generate() }
                } label: {
                    Text(primaryTitle).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 10)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                if model.draft != nil {
                    if model.state == .success && !model.hasChangedActivities {
                        Button("Generate again", action: generate).frame(minHeight: 44)
                    } else {
                        Button("Review previous draft") { showingReview = true }.frame(minHeight: 44)
                    }
                }
            }
        }.padding(20).frame(maxWidth: .infinity).background(.bar)
    }

    private var primaryTitle: LocalizedStringKey {
        switch model.state {
        case .success: model.hasChangedActivities ? "Generate packing list" : "Review packing list"
        case .failure: "Try again"
        default: "Generate packing list"
        }
    }

    private func generate() {
        let language = Bundle.main.preferredLocalizations.first ?? locale.language.languageCode?.identifier ?? "en"
        model.generate(language: language, calendar: calendar)
    }
}

private extension PackingActivity {
    var title: LocalizedStringKey {
        switch self {
        case .walking: "Walking"
        case .sightseeing: "Sightseeing"
        case .hiking: "Hiking"
        case .beach: "Beach"
        case .swimming: "Swimming"
        case .business: "Business"
        case .sports: "Sports"
        case .camping: "Camping"
        case .skiing: "Skiing"
        }
    }
}
