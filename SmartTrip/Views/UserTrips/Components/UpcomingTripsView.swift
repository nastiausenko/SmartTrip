//
//  UpcomingTripsView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.09.2026.
//
import SwiftUI
import SwiftData

struct UpcomingTripsView : View {
    @Query private var upcomingTrips: [Trip]
    @State private var currentTripId: Trip.ID?
    
    let width: CGFloat
    let height: CGFloat
    //    let onCreateTrip: () -> Void
    
    init(width: CGFloat, height: CGFloat) {
        self.width = width
        self.height = height
        
        let today = Calendar.current.startOfDay(for: Date())
        
        _upcomingTrips = Query(filter: #Predicate<Trip> {
            $0.endDate >= today
        }, sort: \.startDate
        )
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Upcoming trips")
                .font(.title2)
                .padding(.horizontal)
            
            if upcomingTrips.isEmpty {
                VStack() {
                    ContentUnavailableView("Create your first trip", systemImage: "suitcase.rolling.and.suitcase")
                    //                        Button("Create", systemImage: "plus") {
                    //                            onCreateTrip()
                    //                        }
                    //                        .buttonStyle(.borderedProminent)
                    //                        .buttonBorderShape(.roundedRectangle(radius: 10))
                }
                .frame(width: .infinity, height: height/2.5)
                
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(upcomingTrips) { trip in
                            NavigationLink {
                                Text(trip.name)
                            } label: {
                                TripCard(trip: trip, width: max(0, width - 32), height: height / 2.5)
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
                    ForEach(upcomingTrips) { trip in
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
    }
}

#Preview {
    HomeView().modelContainer(for: Trip.self, inMemory: true)
}
