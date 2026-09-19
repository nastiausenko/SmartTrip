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
    @State private var currentTrip: Trip.ID?
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: 12) {
                    Text("My Trips")
                        .font(.title)
                        .bold()
                        .padding(.horizontal)
                    VStack {
                        ScrollView(.horizontal) {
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
                                    //                                .containerRelativeFrame(.horizontal)
                                    //
                                }
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 8)
                        }
                        .scrollTargetBehavior(.viewAligned)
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
