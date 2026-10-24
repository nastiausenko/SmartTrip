//
//  TripCard.swift
//  SmartTrip
//
//  Created by Анастасія on 20.09.2026.
//
import SwiftUI
import SwiftData

struct TripCard: View {
    let trip: Trip
    
    let width: CGFloat
    let height: CGFloat
    
    private var today: Date {
        Calendar.current.startOfDay(for: Date())
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(trip.startDate.formatted(.dateTime.day().month(.abbreviated))) - \(trip.endDate.formatted(.dateTime.day().month(.abbreviated)))")
                .font(.headline)
            
            Spacer()
            
            Text(trip.name)
                .font(.title)
            
            if(today <= trip.startDate) {
                Text("\(calculateDaysLeft()) days left")
                    .font(.headline)
            }
            
            if(today > trip.startDate &&
               today <= trip.endDate) {
                Text("Current trip")
                    .font(.headline)
            }
        }
        .foregroundStyle(.white)
        .bold()
        .foregroundStyle(.primary)
        .padding()
        .frame(width: width, height: height, alignment: .bottomLeading)
        .background(Image("Image"))
        .clipShape(
            RoundedRectangle(cornerRadius: 20)
        )
        .shadow(
            color: .black.opacity(0.15),
            radius: 8,
            x: 0,
            y: 3
        )
    }
    
    private func calculateDaysLeft() -> String {
        let today = Calendar.current.startOfDay(for: Date())
        let tripDay = Calendar.current.startOfDay(for: trip.startDate)
        let daysLeft = Calendar.current.dateComponents([.day], from: today, to: tripDay).day ?? 0
        
        return daysLeft.formatted()
    }
}

#Preview {
    HomeView().modelContainer(for: Trip.self, inMemory: true)
}
