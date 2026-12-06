//
//  EditView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.11.2026.
//
import SwiftUI

struct EditView: View {
    let trip: TripPlan

    var body: some View {
        Text("Edit")
            .navigationTitle(trip.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
    }
}
