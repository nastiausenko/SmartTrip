//
//  ContentView.swift
//  SmartTrip
//
//  Created by Анастасія on 10.09.2026.
//

import SwiftUI
import SwiftData

struct MyTripsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Trip.startDate) private var trips: [Trip]
    @State private var createTrip = false
    @State private var tripToEdit: Trip?
    @State private var showDeleteConfirmation = false
    @State private var tripToDelete: Trip?
    @State private var showDeleteError = false
    @State private var deleteErrorMessage = ""
    @State private var showNotifications = false
    @State private var currentTripID: Trip.ID?

    var onOpenProfile: () -> Void = {}

    private var today: Date {
        Calendar.current.startOfDay(for: Date())
    }

    private var availableTrips: [Trip] {
        trips.filter { $0.modelContext != nil && !$0.isDeleted }
    }

    private var currentTrips: [Trip] {
        availableTrips.filter {
            Calendar.current.startOfDay(for: $0.startDate) <= today && $0.endDate >= today
        }
    }

    private var upcomingTrips: [Trip] {
        availableTrips.filter { Calendar.current.startOfDay(for: $0.startDate) > today }
    }

    private var carouselTrips: [Trip] {
        currentTrips.isEmpty ? upcomingTrips : currentTrips
    }

    private var pastTrips: [Trip] {
        availableTrips.filter { $0.endDate < today }.reversed()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header

                    tripCarousel

                    UpcomingTripsView(
                        trips: upcomingTrips,
                        hasCurrentTrip: !currentTrips.isEmpty
                    )

                    PastTripsView(trips: pastTrips)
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
                .accessibilityLabel("Create a new trip")
                .padding(.trailing, 20)
                .padding(.bottom, 12)
            }
            .fullScreenCover(isPresented: $createTrip) {
                CreateTripView()
            }
            .navigationDestination(item: $tripToEdit) { trip in
                EditView(trip: trip)
            }
            .alert("Are you sure?", isPresented: $showDeleteConfirmation, presenting: tripToDelete) { trip in
                Button("Delete", role: .destructive) {
                    removeTrip(trip)
                }
                Button("Cancel", role: .cancel) {
                    tripToDelete = nil
                }
            } message: { trip in
                Text("Delete \"\(trip.name)\"? This action cannot be undone.")
            }
            .alert("Couldn't delete trip", isPresented: $showDeleteError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(deleteErrorMessage)
            }
            .alert("Notifications", isPresented: $showNotifications) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("You have no notifications yet.")
            }
        }
        .tint(TripStyle.blue)
    }

    private var tripCarousel: some View {
        VStack(spacing: 12) {
            if carouselTrips.isEmpty {
                TripHeroView(
                    trip: nil,
                    hasPastTrips: !pastTrips.isEmpty,
                    onCreateTrip: { createTrip = true },
                    onEditTrip: { _ in },
                    onDeleteTrip: { }
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(carouselTrips) { trip in
                            TripHeroView(
                                trip: trip,
                                hasPastTrips: !pastTrips.isEmpty,
                                onCreateTrip: { createTrip = true },
                                onEditTrip: { trip in
                                    tripToEdit = trip
                                },
                                onDeleteTrip: {
                                    tripToDelete = trip
                                    showDeleteConfirmation = true
                                }
                            )
                            .containerRelativeFrame(.horizontal)
                            .id(trip.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .frame(height: 330)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $currentTripID)

                if carouselTrips.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(carouselTrips) { trip in
                            Circle()
                                .fill(
                                    (currentTripID ?? carouselTrips.first?.id) == trip.id
                                        ? TripStyle.blue
                                        : TripStyle.secondary.opacity(0.25)
                                )
                                .frame(width: 7, height: 7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Trip pages")
                    .accessibilityValue("\((carouselTrips.firstIndex { $0.id == currentTripID } ?? 0) + 1) of \(carouselTrips.count)")
                }
            }
        }
        .onChange(of: carouselTrips.map(\.id), initial: true) { _, tripIDs in
            if !tripIDs.contains(where: { $0 == currentTripID }) {
                currentTripID = tripIDs.first
            }
        }
    }

    private func removeTrip(_ trip: Trip) {
        tripToDelete = nil
        if tripToEdit?.id == trip.id {
            tripToEdit = nil
        }
        if currentTripID == trip.id {
            currentTripID = nil
        }

        context.delete(trip)
        do {
            try context.save()
        } catch {
            context.rollback()
            deleteErrorMessage = error.localizedDescription
            showDeleteError = true
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Good morning,")
                    .font(.system(size: 16))
                    .foregroundStyle(TripStyle.secondary)

                Text("Your adventures")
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
            .accessibilityLabel("Notifications")

            Button(action: onOpenProfile) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 39))
                    .foregroundStyle(TripStyle.secondary.opacity(0.65))
                    .background(.white, in: Circle())
            }
            .accessibilityLabel("Open profile")
        }
        .buttonStyle(.plain)
    }
}

#Preview("No trips") {
    HomeView()
        .modelContainer(tripPreviewContainer([]))
}

#Preview("Past trips only") {
    HomeView()
        .modelContainer(tripPreviewContainer([
            previewTrip("Bali Escape", destination: "Indonesia", start: -50, end: -40),
            previewTrip("Japan", destination: "Japan", start: -100, end: -90)
        ]))
}

#Preview("Upcoming trip") {
    HomeView()
        .modelContainer(tripPreviewContainer([
            previewTrip("Paris", destination: "France", start: 30, end: 35)
        ]))
}

#Preview("Several upcoming trips") {
    HomeView()
        .modelContainer(tripPreviewContainer([
            previewTrip("Rome", destination: "Italy", start: 10, end: 14),
            previewTrip("Santorini", destination: "Greece", start: 30, end: 35)
        ]))
}

#Preview("Current and other trips") {
    HomeView()
        .modelContainer(tripPreviewContainer([
            previewTrip("Amalfi Coast", destination: "Italy", start: -2, end: 4),
            previewTrip("Barcelona", destination: "Spain", start: 30, end: 35),
            previewTrip("New York", destination: "USA", start: 50, end: 56),
            previewTrip("Bali Escape", destination: "Indonesia", start: -50, end: -40)
        ]))
}

#Preview("Current trip only") {
    HomeView()
        .modelContainer(tripPreviewContainer([
            previewTrip("Santorini", destination: "Greece", start: -1, end: 4)
        ]))
}

#Preview("Several current trips") {
    HomeView()
        .modelContainer(tripPreviewContainer([
            previewTrip("Amalfi Coast", destination: "Italy", start: -2, end: 4),
            previewTrip("Santorini", destination: "Greece", start: -1, end: 6),
            previewTrip("Rome", destination: "Italy", start: 0, end: 3)
        ]))
}

// Sample trips stay in the preview's temporary storage.
@MainActor
private func tripPreviewContainer(_ trips: [Trip]) -> ModelContainer {
    let container = try! ModelContainer(
        for: Trip.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    for trip in trips {
        container.mainContext.insert(trip)
    }
    return container
}

private func previewTrip(_ name: String, destination: String, start: Int, end: Int) -> Trip {
    let today = Calendar.current.startOfDay(for: Date())
    return Trip(
        name: name,
        tripDescription: "",
        startDate: Calendar.current.date(byAdding: .day, value: start, to: today)!,
        endDate: Calendar.current.date(byAdding: .day, value: end, to: today)!,
        travelersCount: 1
    )
}
