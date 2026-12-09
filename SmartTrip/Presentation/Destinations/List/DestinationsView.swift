import SwiftUI

struct DestinationsView: View {
    @State private var geographicNames = GeographicNamesModel()
    @Environment(\.placeEnrichmentRepository) private var enrichment
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var model: DestinationsViewModel
    @State private var destinationToView: DestinationPlan?
    let repository: any TripRepository
    let onChecklistChange: () -> Void
    @State private var showAddDestination = false
    @State private var destinationToEdit: DestinationPlan?
    @State private var destinationToDelete: DestinationPlan?
    @State private var listIdentity = UUID()
    let locationSearchService: any LocationSearchService
    let onSaveTrip: (TripPlan) throws -> Void

    init(
        trip: TripPlan,
        repository: any TripRepository,
        onChecklistChange: @escaping () -> Void,
        locationSearchService: any LocationSearchService,
        onSaveTrip: @escaping (TripPlan) throws -> Void,
    ) {
        self.repository = repository
        self.onChecklistChange = onChecklistChange
        self.locationSearchService = locationSearchService
        self.onSaveTrip = onSaveTrip
        _model = State(initialValue: DestinationsViewModel(trip: trip, onSave: onSaveTrip))
    }

    var body: some View {
        List {
            Section {
                ForEach(Array(model.trip.destinations.enumerated()), id: \.element.id) { index, destination in
                    DestinationCard(
                        destination: destination,
                        displayName: geographicNames.name(.destinationName(destination)),
                        number: index + 1,
                        onOpen: { destinationToView = destination },
                        onEdit: { destinationToEdit = destination },
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        // A destructive swipe button can hide the row before confirmation.
                        Button {
                            destinationToDelete = destination
                        } label: {
                            Label(L10n.text("Delete"), systemImage: "trash")
                        }
                        .tint(.red)
                    }
                }
                .onMove { offsets, destination in
                    if !model.moveDestinations(from: offsets, to: destination) {
                        // Reset the native list's visual move if persistence fails.
                        listIdentity = UUID()
                    }
                }
            } footer: {
                if !model.trip.destinations.isEmpty {
                    Text(
                        L10n
                            .text(
                                "Touch and hold a stop to drag it to a new position. Swipe left to delete. Changes are saved automatically.",
                            ),
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(TripStyle.secondary)
                }
            }
        }
        .id(listIdentity)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(TripStyle.background.ignoresSafeArea())
        .tint(TripStyle.blue)
        .overlay {
            if model.trip.destinations.isEmpty {
                ContentUnavailableView {
                    Label(L10n.text("No destinations yet"), systemImage: "mappin.and.ellipse")
                } description: {
                    Text(L10n.text("Plan your route, one stop at a time."))
                } actions: {
                    Button(L10n.text("Add destination")) { showAddDestination = true }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "arrow.left")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(L10n.text("Back"))
                Text(L10n.text("Destinations"))
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(TripStyle.ink)
                Spacer()
                Button { showAddDestination = true } label: {
                    Image(systemName: "plus")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(L10n.text("Add destination"))
            }
            .font(.system(size: 20))
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .background(TripStyle.background)
        }
        .navigationDestination(item: $destinationToView) { destination in
            DestinationDetailsView(
                trip: model.trip,
                destinationID: destination.id,
                repository: repository,
                locationSearchService: locationSearchService,
                onSaveTrip: onSaveTrip,
                onChange: onChecklistChange,
            )
        }
        .task(id: "\(model.trip.destinations.hashValue):\(locale.identifier)") {
            await geographicNames.load(
                model.trip.destinations.map { .destinationName($0) },
                language: locale.language.languageCode?.identifier ?? "en",
                repository: enrichment,
            )
        }
        .onAppear { model.reload(using: repository) }
        .toolbar(.hidden, for: .navigationBar)
        .preference(key: TripTabBarHiddenKey.self, value: true)
        .sheet(isPresented: $showAddDestination) {
            AddDestinationView(
                searchService: locationSearchService,
                trip: model.trip,
                onSaveDestination: model.saveDestination,
            )
        }
        .sheet(item: $destinationToEdit) { destination in
            AddDestinationView(
                searchService: locationSearchService,
                destination: destination,
                trip: model.trip,
                onSaveDestination: model.saveDestination,
            )
        }
        .confirmationDialog(L10n.text("Delete destination?"), isPresented: Binding(
            get: { destinationToDelete != nil },
            set: {
                if !$0 {
                    destinationToDelete = nil
                }
            },
        ), titleVisibility: .visible, presenting: destinationToDelete) { destination in
            Button(L10n.format("Delete %@", String(describing: destination.name)), role: .destructive) {
                model.deleteDestination(id: destination.id)
                destinationToDelete = nil
            }.foregroundStyle(.red).tint(.red)
            Button(L10n.text("Cancel"), role: .cancel) { destinationToDelete = nil }
        } message: { destination in
            Text(L10n.format(
                "Delete %@ from this trip? Its saved places will also be deleted.",
                String(describing: destination.name),
            ))
        }
        .alert(L10n.text("Couldn't save changes"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: {
                if !$0 {
                    model.errorMessage = nil
                }
            },
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}
