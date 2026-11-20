//
//  ViewTripView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.11.2026.
//
import SwiftUI

struct ViewTripView: View {
    let trip: Trip

    var body: some View {
        Text("View Trip")
            .navigationTitle(trip.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
    }
}
