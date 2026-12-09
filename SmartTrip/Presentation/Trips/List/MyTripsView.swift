//
//  MyTripsView.swift
//  SmartTrip
//
//  Created by Анастасія on 10.09.2026.
//

import SwiftUI

struct MyTripsView: View {
    let repository: any TripRepository
    let locationSearchService: any LocationSearchService
    let profilePhotoURL: URL?
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: MyTripsViewModel
    @State private var tripToViewID: UUID?
    @State private var createTrip = false
    @State private var tripToEdit: TripPlan?
    @State private var showDeleteConfirmation = false
    @State private var tripToDelete: TripPlan?
    @State private var showDeleteError = false
    @State private var deleteErrorMessage = ""
    @State private var showNotifications = false
    @State private var currentTripID: TripPlan.ID?

    var onOpenProfile: () -> Void = {}

    init(
        repository: any TripRepository,
        locationSearchService: any LocationSearchService,
        profilePhotoURL: URL? = nil,
        onOpenProfile: @escaping () -> Void = {},
    ) {
        self.repository = repository
        self.locationSearchService = locationSearchService
        self.profilePhotoURL = profilePhotoURL
        _viewModel = State(initialValue: MyTripsViewModel(repository: repository))
        self.onOpenProfile = onOpenProfile
    }

    private var currentTrips: [TripPlan] {
        viewModel.currentTrips(now: Date())
    }

    private var upcomingTrips: [TripPlan] {
        viewModel.upcomingTrips(now: Date())
    }

    private var carouselTrips: [TripPlan] {
        currentTrips.isEmpty ? upcomingTrips : currentTrips
    }

    private var pastTrips: [TripPlan] {
        viewModel.pastTrips(now: Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header

                    tripCarousel

                    UpcomingTripsView(
                        trips: upcomingTrips,
                        hasCurrentTrip: !currentTrips.isEmpty,
                        onOpenTrip: { tripToViewID = $0.id },
                    )

                    PastTripsView(trips: pastTrips, onOpenTrip: { tripToViewID = $0.id })
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 88)
            }
            .scrollIndicators(.hidden)
            .background(TripStyle.background)
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottomTrailing) {
                Button {
                    createTrip = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 25, weight: .light))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(TripStyle.blue, in: Circle())
                        .shadow(color: TripStyle.blue.opacity(0.25), radius: 10, y: 4)
                }
                .accessibilityLabel(L10n.text("Create a new trip"))
                .padding(.trailing, 20)
                .padding(.bottom, 12)
            }
            .fullScreenCover(isPresented: $createTrip) {
                CreateTripView(locationSearchService: locationSearchService, onCreateTrip: viewModel.save)
            }
            .navigationDestination(item: $tripToViewID) { id in
                if let trip = viewModel.trips.first(where: { $0.id == id }) {
                    ViewTripView(
                        trip: trip,
                        repository: repository,
                        onChecklistChange: viewModel.load,
                        locationSearchService: locationSearchService,
                        onSaveTrip: viewModel.save,
                        onDeleteTrip: viewModel.deleteTrip,
                    )
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { tripToEdit != nil },
                set: {
                    if !$0 {
                        tripToEdit = nil
                    }
                },
            )) {
                if let tripToEdit {
                    EditView(trip: tripToEdit, locationSearchService: locationSearchService, onSaveTrip: viewModel.save)
                }
            }
            .alert(L10n.text("Are you sure?"), isPresented: $showDeleteConfirmation, presenting: tripToDelete) { trip in
                Button(L10n.text("Delete"), role: .destructive) {
                    removeTrip(trip)
                }.foregroundStyle(.red).tint(.red)
                Button(L10n.text("Cancel"), role: .cancel) {
                    tripToDelete = nil
                }
            } message: { trip in
                Text(L10n.format("Delete \"%@\"? This action cannot be undone.", String(describing: trip.name)))
            }
            .alert(L10n.text("Couldn't delete trip"), isPresented: $showDeleteError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteErrorMessage)
            }
            .alert(L10n.text("Notifications"), isPresented: $showNotifications) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(L10n.text("You have no notifications yet."))
            }
        }
        .tint(TripStyle.blue)
        .task { viewModel.load() }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                viewModel.load()
            }
        }
        .alert(L10n.text("Couldn't load trips"), isPresented: Binding(
            get: { viewModel.loadErrorMessage != nil },
            set: {
                if !$0 {
                    viewModel.loadErrorMessage = nil
                }
            },
        )) {
            Button(L10n.text("Retry")) { viewModel.load() }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(viewModel.loadErrorMessage ?? "")
        }
    }

    private var tripCarousel: some View {
        VStack(spacing: 12) {
            if carouselTrips.isEmpty {
                TripHeroView(
                    trip: nil,
                    hasPastTrips: !pastTrips.isEmpty,
                    onCreateTrip: { createTrip = true },
                    onOpenTrip: { tripToViewID = $0.id },
                    onEditTrip: { _ in },
                    onDeleteTrip: {},
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(carouselTrips) { trip in
                            TripHeroView(
                                trip: trip,
                                hasPastTrips: !pastTrips.isEmpty,
                                onCreateTrip: { createTrip = true },
                                onOpenTrip: { tripToViewID = $0.id },
                                onEditTrip: { trip in
                                    tripToEdit = trip
                                },
                                onDeleteTrip: {
                                    tripToDelete = trip
                                    showDeleteConfirmation = true
                                },
                            )
                            .containerRelativeFrame(.horizontal)
                            .id(trip.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .frame(height: 290)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $currentTripID)

                if carouselTrips.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(carouselTrips) { trip in
                            Circle()
                                .fill(
                                    (currentTripID ?? carouselTrips.first?.id) == trip.id
                                        ? TripStyle.blue
                                        : TripStyle.secondary.opacity(0.25),
                                )
                                .frame(width: 7, height: 7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.text("Trip pages"))
                    .accessibilityValue(L10n.format(
                        "%@ of %@",
                        String(describing: (carouselTrips.firstIndex { $0.id == currentTripID } ?? 0) + 1),
                        String(describing: carouselTrips.count),
                    ))
                }
            }
        }
        .onChange(of: carouselTrips.map(\.id), initial: true) { _, tripIDs in
            if !tripIDs.contains(where: { $0 == currentTripID }) {
                currentTripID = tripIDs.first
            }
        }
    }

    private func removeTrip(_ trip: TripPlan) {
        tripToDelete = nil
        if tripToEdit?.id == trip.id {
            tripToEdit = nil
        }
        if currentTripID == trip.id {
            currentTripID = nil
        }

        do {
            try viewModel.deleteTrip(id: trip.id)
        } catch {
            deleteErrorMessage = L10n.error(error)
            showDeleteError = true
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text("Good morning,"))
                    .font(.system(size: 16))
                    .foregroundStyle(TripStyle.secondary)

                Text(L10n.text("Your adventures"))
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(TripStyle.ink)
            }

            Spacer(minLength: 0)

            Button {
                showNotifications = true
            } label: {
                Image(systemName: "bell")
                    .font(.system(size: 20))
                    .foregroundStyle(TripStyle.secondary)
                    .frame(width: 32, height: 44)
            }
            .accessibilityLabel(L10n.text("Notifications"))

            Button(action: onOpenProfile) {
                AsyncImage(url: profilePhotoURL) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 39))
                            .foregroundStyle(TripStyle.secondary.opacity(0.65))
                            .background(.white, in: Circle())
                    }
                }
                .frame(width: 39, height: 39)
                .clipShape(Circle())
            }
            .accessibilityLabel(L10n.text("Open profile"))
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
    #Preview("No trips") {
        HomeView(repository: PreviewTripRepository(trips: []), locationSearchService: PreviewLocationSearchService())
    }

    #Preview("Past trips only") {
        HomeView(repository: PreviewTripRepository(trips: [
            previewTrip("Bali Escape", destination: "Indonesia", start: -50, end: -40),
            previewTrip("Japan", destination: "Japan", start: -100, end: -90),
        ]), locationSearchService: PreviewLocationSearchService())
    }

    #Preview("Upcoming trip") {
        HomeView(repository: PreviewTripRepository(trips: [
            previewTrip("Paris", destination: "France", start: 30, end: 35),
        ]), locationSearchService: PreviewLocationSearchService())
    }

    #Preview("Several upcoming trips") {
        HomeView(repository: PreviewTripRepository(trips: [
            previewTrip("Rome", destination: "Italy", start: 10, end: 14),
            previewTrip("Santorini", destination: "Greece", start: 30, end: 35),
        ]), locationSearchService: PreviewLocationSearchService())
    }

    #Preview("Current and other trips") {
        HomeView(repository: PreviewTripRepository(trips: [
            previewTrip("Amalfi Coast", destination: "Italy", start: -2, end: 4),
            previewTrip("Barcelona", destination: "Spain", start: 30, end: 35),
            previewTrip("New York", destination: "USA", start: 50, end: 56),
            previewTrip("Bali Escape", destination: "Indonesia", start: -50, end: -40),
        ]), locationSearchService: PreviewLocationSearchService())
    }

    #Preview("Current trip only") {
        HomeView(repository: PreviewTripRepository(trips: [
            previewTrip("Santorini", destination: "Greece", start: -1, end: 4),
        ]), locationSearchService: PreviewLocationSearchService())
    }

    #Preview("Several current trips") {
        HomeView(repository: PreviewTripRepository(trips: [
            previewTrip("Amalfi Coast", destination: "Italy", start: -2, end: 4),
            previewTrip("Santorini", destination: "Greece", start: -1, end: 6),
            previewTrip("Rome", destination: "Italy", start: 0, end: 3),
        ]), locationSearchService: PreviewLocationSearchService())
    }

    private func previewTrip(_ name: String, destination: String, start: Int, end: Int) -> TripPlan {
        let today = Calendar.current.startOfDay(for: Date())
        return TripPlan(
            name: name,
            tripDescription: "",
            destinations: [DestinationPlan(name: destination)],
            startDate: Calendar.current.date(byAdding: .day, value: start, to: today),
            endDate: Calendar.current.date(byAdding: .day, value: end, to: today),
            travelersCount: 1,
        )
    }
#endif
