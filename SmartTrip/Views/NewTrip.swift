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
    @Environment(\.dismiss) var dismiss
    @State var tripName = ""
    @State var destination = ""
    @State var startDate = Date()
    @State var endDate = Date()
    var body: some View {
        NavigationStack {

                Form{
                    TextField("Name", text: $tripName)
                    TextField("Destination", text: $destination)
                    DatePicker("Start Date", selection: $startDate, displayedComponents: [.date])
                    DatePicker("End Date", selection: $endDate, in: startDate..., displayedComponents: [.date])
                    Button("Create") {
                        let newTrip = Trip(name: tripName, destination: destination, startDate: startDate, endDate: endDate, places: [])
                        context.insert(newTrip)
                        dismiss()
                    }
                    .disabled(tripName.isEmpty || destination.isEmpty)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.vertical)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 10))
                    .navigationTitle("New Trip")
                }
            
        }
//        Image("Image")
//            .resizable()
//            .cornerRadius(12)
//            .aspectRatio(contentMode: .fit)
    }
}

#Preview {
    NewTripView()
}
