//
//  NewTrip.swift
//  SmartTrip
//
//  Created by Анастасія on 18.09.2026.
//

import SwiftUI
import SwiftData

struct NewTripView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    
    @State private var tripName = ""
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var addDestination = false
    
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Trip")
                        .font(.title3)
                        .bold()
                    
                    TextField("Trip Name", text: $tripName)
                        .textFieldStyle(.roundedBorder)
                }
                
                VStack(alignment: .leading, spacing: 8) {
                    Text("Travel dates")
                        .font(.title3)
                        .bold()
                    
                    HStack(spacing: 8) {
                        DatePicker(
                            "",
                            selection: $startDate,
                            displayedComponents: .date
                        )
                        .labelsHidden()

                        Text("—")

                        DatePicker(
                            "",
                            selection: $endDate,
                            in: startDate...,
                            displayedComponents: .date
                        )
                        .labelsHidden()
                    }
                }
                
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Destinations")
                            .font(.title3)
                            .bold()
                        
                        Spacer()
                        
                        Button("Add", systemImage: "plus") {
                            addDestination = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    
                    ContentUnavailableView(
                        "No destinations",
                        systemImage: "map",
                        description: Text("Add your first destination to start planning your trip.")
                    )
                    .frame(maxWidth: .infinity)
                }
                
                Spacer()
                
                Button("Create") {
                    createTrip()
                }
                .disabled(tripName.isEmpty)
                .frame(maxWidth: .infinity)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 10))
            }
            .padding()
            .navigationTitle("New Trip")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $addDestination) {
                AddDestinationView()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(.blue)
                }
            }
        }
    }
    
    private func createTrip() {
        let newTrip = Trip(
            name: tripName,
            destination: "temp",
            startDate: startDate,
            endDate: endDate,
            places: []
        )
        
        context.insert(newTrip)
        dismiss()
    }
}

#Preview {
    NewTripView()
}
