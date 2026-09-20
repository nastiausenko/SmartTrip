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
    
    let onCreateTrip: () -> Void
    
    var body: some View {
        GeometryReader { geometry in
            
            VStack(alignment: .leading, spacing: 12) {
                Text("Upcoming")
                    .font(.title2)
                
                if myTrips.isEmpty {
                    VStack(alignment: .center) {
                        ContentUnavailableView("Create your first trip", systemImage: "suitcase.rolling.and.suitcase")
                        Button("Create", systemImage: "plus") {
                            onCreateTrip()
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.roundedRectangle(radius: 10))
                    }
                    .frame(width: .infinity, height: 240)
                    
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(myTrips) { trip in
                                NavigationLink {
                                    Text(trip.name)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(trip.name)
                                            .font(.headline)
                                        
                                        Text(trip.destination)
                                            .font(.title2)
                                    }
                                    .foregroundStyle(.primary)
                                    .padding()
                                    .frame(width: geometry.size.width - 70, height: 240, alignment: .bottomLeading)
                                    .background(Color(.systemBackground))
                                    .clipShape(
                                        RoundedRectangle(cornerRadius: 10)
                                    )
                                    .shadow(
                                        color: .black.opacity(0.15),
                                        radius: 8,
                                        x: 0,
                                        y: 3
                                    )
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
            .padding(.horizontal)
        }
    }
}

#Preview {
    HomeView().modelContainer(for: Trip.self, inMemory: true)
}
