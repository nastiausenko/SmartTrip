//
//  ContentView.swift
//  SmartTrip
//
//  Created by Анастасія on 10.09.2026.
//

import SwiftUI
import SwiftData

struct MyTripsView: View {
    @Query(sort: \Trip.startDate) private var myTrips: [Trip]
    @State private var createTrip = false
    @State private var currentTripId: Trip.ID?
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: 12) {
                    Text("My Trips")
                        .font(.title)
                        .bold()
                        .padding(.horizontal)
                    
                    VStack {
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
                    .padding()

                    Spacer()
                }
                
            }
                .padding(.top)
                .toolbar {
                    Button {
                        createTrip = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .imageScale(.large)
                    }
                }
        
            .sheet(isPresented: $createTrip) {
                NewTripView()
            }
        }
    }
}

#Preview {
    MyTripsView()
        .modelContainer(for: Trip.self, inMemory: true)
}
