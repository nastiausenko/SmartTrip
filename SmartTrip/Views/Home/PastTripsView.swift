//
//  PastTripsView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.09.2026.
//
import SwiftUI
import SwiftData

struct PastTripsView: View {
    @Query private var pastTrips: [Trip]
    
    let width: CGFloat
    let height: CGFloat
    
    init(width: CGFloat, height: CGFloat) {
        self.width = width
        self.height = height
        
        let today = Calendar.current.startOfDay(for: Date())
        
        _pastTrips = Query(filter: #Predicate<Trip> {
            $0.endDate < today
        }, sort: \.startDate
        )
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Past trips")
                .font(.title2)
                .padding(.horizontal)
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(pastTrips) { trip in
                        NavigationLink {
                            Text(trip.name)
                        } label: {
                            TripCard(trip: trip, width: width/2, height: width/2)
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
        }
    }
}

#Preview {
    HomeView().modelContainer(for: Trip.self, inMemory: true)
}

