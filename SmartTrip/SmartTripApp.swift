//
//  SmartTripApp.swift
//  SmartTrip
//
//  Created by Анастасія on 10.09.2026.
//

import SwiftUI
import SwiftData

@main
struct SmartTripApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
        }
        .modelContainer(for: Trip.self)
    }
    
    init() {
        print(URL.applicationSupportDirectory.path(percentEncoded: false))
    }
}
