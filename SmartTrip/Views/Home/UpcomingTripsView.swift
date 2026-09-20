//
//  UpcomingTripsView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.09.2026.
//
import SwiftUI
import SwiftData

struct UpcomingTripsView : View {
    @Query(sort: \Trip.startDate) private var myTrips: [Trip]
    @State private var currentTripId: Trip.ID?
    
//    let onCreateTrip: () -> Void
    
    var body: some View {
        GeometryReader { geometry in
            
            VStack(alignment: .leading, spacing: 12) {
                Text("Upcoming")
                    .font(.title2)
                    .padding(.horizontal)
                
                if myTrips.isEmpty {
                    VStack(alignment: .center) {
                        ContentUnavailableView("Create your first trip", systemImage: "suitcase.rolling.and.suitcase")
//                        Button("Create", systemImage: "plus") {
//                            onCreateTrip()
//                        }
//                        .buttonStyle(.borderedProminent)
//                        .buttonBorderShape(.roundedRectangle(radius: 10))
                    }
                    .frame(width: .infinity, height: geometry.size.height/2)
                    
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(myTrips) { trip in
                                NavigationLink {
                                    Text(trip.name)
                                } label: {
                                    TripCard(trip: trip, width: geometry.size.width, height: geometry.size.height)
                                }
                                .scrollTransition(.interactive, axis: .horizontal) {
                                    view, phase in view
                                        .opacity(phase.isIdentity ? 1 : 0.8)
                                        .scaleEffect(phase.isIdentity ? 1 : 0.95)
                                }
                                .id(trip.id)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $currentTripId)
                    
                    HStack(spacing: 6) {
                        ForEach(myTrips) { trip in
                            Circle()
                                .fill(
                                    currentTripId == trip.id
                                    ? Color.primary
                                    : Color.secondary.opacity(0.3)
                                )
                                .frame(width: 7, height: 7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
            }
//            .padding(.horizontal)
        }
    }
}

#Preview {
    HomeView().modelContainer(for: Trip.self, inMemory: true)
}
