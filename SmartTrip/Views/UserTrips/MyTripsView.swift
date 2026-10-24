//
//  ContentView.swift
//  SmartTrip
//
//  Created by Анастасія on 10.09.2026.
//

import SwiftUI
import SwiftData

struct MyTripsView: View {
    @State private var createTrip = false
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center) {
                        Text("Your advantures")
                            .font(.title)
                            .bold()
                            .padding(.horizontal)
                        
                        Spacer()
                        
                        Button {
                            createTrip = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .imageScale(.large)
                                .padding()
                        }
                    }
                    
                    UpcomingTripsView(width: geometry.size.width, height: geometry.size.height)
                    
                    PastTripsView(width: geometry.size.width, height: geometry.size.height)
                    
                }
                .padding(.top)
                .sheet(isPresented: $createTrip) {
                    NewTripView()
                }
            }
        }
    }
}

#Preview {
    MyTripsView()
        .modelContainer(for: Trip.self, inMemory: true)
}
