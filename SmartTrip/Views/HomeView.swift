//
//  HomeView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.09.2026.
//
import SwiftUI
import SwiftData

enum Tabs {
    case home, explore, profile
}

struct HomeView: View {
    @State var selectedTab: Tabs = .home
    
    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Home", systemImage: "airplane.up.right", value: .home) {
                MyTripsView()
            }
            
            Tab("Explore", systemImage: "safari", value: .explore) {
                Text("Explore")
                    .font(.title)
            }
            
            Tab("Profile", systemImage: "person", value: .profile) {
                Text("Profile")
                    .font(.title)
            }
        }
    }
}

#Preview {
    HomeView().modelContainer(for: Trip.self, inMemory: true)
}
